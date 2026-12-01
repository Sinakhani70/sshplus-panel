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
	target := c.probeTarget()
	if _, err := c.measure(target, 15*time.Second); err != nil {
		var se *ServerError
		if errors.As(err, &se) {
			// the server answered with an error for the probe target: the PSK and obfs are right
			c.log("Snell server reachable (it refused the probe target: %s)", se.Msg)
		} else {
			c.cancel()
			return fmt.Errorf("%s", explain(err))
		}
	}
	c.link.Store(true)
	if c.pingTarget != "" && c.pingTarget != "off" {
		c.wg.Add(1)
		go c.pingLoop()
	}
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
	for {
		select {
		case <-c.ctx.Done():
			return
		case <-t.C:
			if ms, err := c.measure(c.pingTarget, 5*time.Second); err == nil {
				c.ping.Store(ms)
				c.link.Store(true)
			} else {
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
	if err := conn.WaitReady(); err != nil {
		return -1, err
	}
	ms := time.Since(start).Milliseconds()
	if ms < 1 {
		ms = 1
	}
	return ms, nil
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
