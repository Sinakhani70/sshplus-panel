package snell

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Client is a Snell "outbound": a server description plus traffic counters and a
// latency probe. Snell has no long-lived tunnel; every TCP flow and every UDP
// flow opens its own connection to the server.
type Client struct {
	cfg        Config
	pingTarget string
	log        func(string, ...any)
	ctr        Counters
	ping       atomic.Int64 // ms, -1 unknown
	link       atomic.Bool

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup
}

// NewClient creates a client. pingTarget is the host:port timed through the
// server ("off" or "" uses 1.1.1.1:443 for the start-up check only).
func NewClient(cfg Config, pingTarget string, logf func(string, ...any)) *Client {
	ctx, cancel := context.WithCancel(context.Background())
	c := &Client{cfg: cfg, pingTarget: pingTarget, log: logf, ctx: ctx, cancel: cancel}
	c.ping.Store(-1)
	if c.log == nil {
		c.log = func(string, ...any) {}
	}
	return c
}

// Start proves that the server answers with this PSK/obfs (so a wrong secret is
// reported at once, not as a silent stall) and starts the latency probe.
func (c *Client) Start() error {
	sum := sha256.Sum256([]byte(c.cfg.PSK))
	c.log("Snell server %s: PSK fingerprint %x (%d characters), obfs %q - compare the fingerprint with `printf %%s \"$PSK\" | sha256sum | cut -c1-8` of the server's psk", c.cfg.addr(), sum[:4], len(c.cfg.PSK), c.cfg.Obfs)
	switch v := normVersion(c.cfg.Version); {
	case v >= 4:
		c.log("Snell v%d: speaking the v4 protocol (v4 and v5 servers accept it)", v)
	case v == 3:
		c.log("Snell v3: TCP and UDP")
	default:
		c.log("Snell v%d: TCP only (no UDP in this version; DNS goes over TCP)", v)
	}
	// The server answers a request only after it has connected to the requested destination, so a
	// destination its network cannot reach looks like a dead server: silence, no error. A wrong PSK
	// is different: the server logs "Decryption failed" and drops the connection. So:
	//   answer (tunnel or error reply) -> server and secret are fine
	//   silence until the timeout      -> the server accepted the request but cannot reach THAT target
	//   closed / reset                 -> wrong secret, obfs or version
	// Probe the configured target and a few well-known ones in parallel; the first that answers also
	// becomes the latency target.
	targets := []string{c.probeTarget()}
	for _, t := range []string{"cp.cloudflare.com:80", "connectivitycheck.gstatic.com:80", "www.google.com:443", "8.8.8.8:53"} {
		if t != targets[0] {
			targets = append(targets, t)
		}
	}
	type result struct {
		target string
		err    error
	}
	res := make(chan result, len(targets))
	for _, t := range targets {
		go func(t string) {
			_, err := c.measure(t, probeTimeout)
			res <- result{t, err}
		}(t)
	}
	var winner string
	winnerIsErr := false
	timeouts := 0
	var firstErr error
	for range targets {
		r := <-res
		var se *ServerError
		switch {
		case r.err == nil:
			if winner == "" || winnerIsErr {
				winner, winnerIsErr = r.target, false
			}
		case errors.As(r.err, &se):
			c.log("Snell server reachable (it refused %s: %s)", r.target, se.Msg)
			if winner == "" {
				winner, winnerIsErr = r.target, true
			}
		case errors.Is(r.err, context.DeadlineExceeded) || isTimeout(r.err):
			timeouts++
		default:
			if firstErr == nil {
				firstErr = r.err
			}
		}
	}
	switch {
	case winner != "":
		if winner != targets[0] {
			c.log("Snell: the server cannot reach %s; latency is measured to %s", targets[0], winner)
		}
		c.pingTarget = winner
	case timeouts > 0:
		// accepted but silent everywhere: the PSK is right (a wrong one is dropped at once), the
		// server just does not reach the probe targets; real traffic decides
		c.log("Snell: the server accepted the connection but answered none of the probe targets within %v - continuing without a latency measurement", probeTimeout)
		c.pingTarget = "off"
	default:
		c.cancel()
		return fmt.Errorf("%s", explain(firstErr))
	}
	c.link.Store(true)
	if ms, err := c.rtt(5 * time.Second); err == nil {
		c.ping.Store(ms)
	}
	c.wg.Add(1)
	go c.pingLoop()
	return nil
}

func (c *Client) probeTarget() string {
	if c.pingTarget == "" || c.pingTarget == "off" {
		return "1.1.1.1:443"
	}
	return c.pingTarget
}

func (c *Client) Stop() {
	c.cancel()
	c.wg.Wait()
	c.link.Store(false)
}

func (c *Client) pingLoop() {
	defer c.wg.Done()
	t := time.NewTicker(3 * time.Second)
	defer t.Stop()
	fails := 0
	for {
		select {
		case <-c.ctx.Done():
			return
		case <-t.C:
			ms, err := c.rtt(5 * time.Second)
			if err == nil {
				fails = 0
				c.ping.Store(ms)
				c.link.Store(true)
			} else if fails++; fails >= 3 { // one lost probe is not a lost link
				c.ping.Store(-1)
				c.link.Store(false)
			}
		}
	}
}

// measure times "connect to target through the server" until the server's OK.
func (c *Client) measure(target string, timeout time.Duration) (int64, error) {
	ctx, cancel := context.WithTimeout(c.ctx, timeout)
	defer cancel()
	start := time.Now()
	conn, err := c.cfg.DialTCP(ctx, nil, target)
	if err != nil {
		return -1, err
	}
	defer conn.Close()
	conn.SetReadDeadline(time.Now().Add(timeout))
	err = conn.WaitReady()
	ms := time.Since(start).Milliseconds()
	if ms < 1 {
		ms = 1
	}
	var se *ServerError
	if err != nil && !errors.As(err, &se) {
		return -1, err
	}
	return ms, err // an error reply from the server still is a valid round trip
}

// DialTCP opens a stream to host:port through the server.
func (c *Client) DialTCP(hostport string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(c.ctx, 20*time.Second)
	defer cancel()
	return c.cfg.DialTCP(ctx, &c.ctr, hostport)
}

// Flow is one UDP flow (one destination) over its own Snell connection.
type Flow struct {
	u   *UDPConn
	dst netip.AddrPort
}

// OpenUDP starts a UDP flow towards dst.
func (c *Client) OpenUDP(dst netip.AddrPort) (*Flow, error) {
	ctx, cancel := context.WithTimeout(c.ctx, 20*time.Second)
	defer cancel()
	u, err := c.cfg.DialUDP(ctx, &c.ctr)
	if err != nil {
		return nil, err
	}
	return &Flow{u: u, dst: dst}, nil
}

func (f *Flow) Send(p []byte) error { return f.u.WriteTo(p, f.dst) }

// Recv returns the next datagram or an error on timeout / end of session.
func (f *Flow) Recv(timeout time.Duration) ([]byte, error) {
	f.u.SetReadDeadline(time.Now().Add(timeout))
	p, _, err := f.u.ReadFrom()
	if err != nil {
		var ne net.Error
		if errors.As(err, &ne) && ne.Timeout() {
			return nil, errors.New("timeout")
		}
		return nil, err
	}
	return p, nil
}

func (f *Flow) Close() { f.u.Close() }

// UDPEnabled reports whether UDP flows can be opened (Snell v3 and later).
func (c *Client) UDPEnabled() bool { return c.cfg.UDPSupported() }

func (c *Client) Up() int64       { return c.ctr.Up.Load() }
func (c *Client) Down() int64     { return c.ctr.Down.Load() }
func (c *Client) PingMs() int64   { return c.ping.Load() }
func (c *Client) Connected() bool { return c.link.Load() }

// explain turns a start-up failure into advice a user can act on.
func explain(err error) string {
	msg := err.Error()
	switch {
	case strings.Contains(msg, "refused"):
		return "connection refused - the Snell service is not running on that port (a CK.VPN account that expired or used up its volume is stopped by the panel), or the port is wrong"
	case strings.Contains(msg, "timeout") || strings.Contains(msg, "deadline"):
		return "the Snell server did not answer in time - check the address and port, the server firewall, or whether the PSK/obfs is right"
	case strings.Contains(msg, "EOF") || strings.Contains(msg, "reset"):
		return "the Snell server closed the connection - the PSK, obfs or version does not match the server"
	}
	return "the Snell server did not accept the connection (" + msg + ") - check address, port, PSK and obfs"
}

// probeTimeout bounds one start-up probe (a variable so tests can shorten it).
var probeTimeout = 6 * time.Second

func isTimeout(err error) bool {
	var ne net.Error
	return errors.As(err, &ne) && ne.Timeout()
}

// rtt is the network round trip to the Snell server: the time of a TCP connect to its port. It is
// what a ping to the server shows. (Timing "connect to a target through the server" instead would
// include the server's own connect to that target, seconds when the target is slow or blocked.)
func (c *Client) rtt(timeout time.Duration) (int64, error) {
	ctx, cancel := context.WithTimeout(c.ctx, timeout)
	defer cancel()
	start := time.Now()
	conn, err := c.cfg.dialRaw(ctx, nil)
	if err != nil {
		return -1, err
	}
	ms := time.Since(start).Milliseconds()
	conn.Close()
	if ms < 1 {
		ms = 1
	}
	return ms, nil
}
