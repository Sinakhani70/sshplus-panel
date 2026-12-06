package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"time"

	"ckclient/snell"
	"ckclient/vless"
)

// Outbound is where the traffic of the app goes: an SSH tunnel (UDP via UDPGW)
// or a Snell server.
type Outbound interface {
	Start() error
	Stop()
	DialTCP(hostport string) (net.Conn, error)
	OpenUDP(dst netip.AddrPort) (UDPFlow, error)
	UDPEnabled() bool
	Counters() (up, down int64)
	PingMs() int64
	Connected() bool
}

// UDPFlow is one UDP flow to one destination.
type UDPFlow interface {
	Send([]byte) error
	Recv(time.Duration) ([]byte, error)
	Close()
}

// ---- SSH ----

func (t *Tunnel) UDPEnabled() bool { return t.p.UdpgwEnabled }

func (t *Tunnel) OpenUDP(dst netip.AddrPort) (UDPFlow, error) {
	if !t.p.UdpgwEnabled {
		return nil, net.ErrClosed
	}
	return t.gw.Open(dst)
}

func (t *Tunnel) Counters() (int64, int64) { return t.Up.Load(), t.Down.Load() }

// ---- Snell ----

type snellOutbound struct{ c *snell.Client }

func newSnellOutbound(p *Profile, logf func(string, ...any)) *snellOutbound {
	cfg := snell.Config{Host: p.Host, Port: p.Port, DialAddr: p.dialAddr, PSK: p.PSK, Obfs: p.Obfs, ObfsHost: p.ObfsHost, Version: p.SnellVersion}
	return &snellOutbound{c: snell.NewClient(cfg, p.PingTarget, logf)}
}

func (s *snellOutbound) Start() error                        { return s.c.Start() }
func (s *snellOutbound) Stop()                               { s.c.Stop() }
func (s *snellOutbound) DialTCP(hp string) (net.Conn, error) { return s.c.DialTCP(hp) }
func (s *snellOutbound) UDPEnabled() bool                    { return s.c.UDPEnabled() }
func (s *snellOutbound) Counters() (int64, int64)            { return s.c.Up(), s.c.Down() }
func (s *snellOutbound) PingMs() int64                       { return s.c.PingMs() }
func (s *snellOutbound) Connected() bool                     { return s.c.Connected() }
func (s *snellOutbound) OpenUDP(dst netip.AddrPort) (UDPFlow, error) {
	f, err := s.c.OpenUDP(dst)
	if err != nil {
		return nil, err
	}
	return f, nil
}

// ---- VLESS ----

type vlessOutbound struct {
	c        *vless.Client
	addr     string
	up, down atomic.Int64
	ping     atomic.Int64
	link     atomic.Bool
	done     chan struct{}
	hy2      bool // Hysteria 2 (QUIC over UDP): probes go through the server, not to its TCP port
}

type vlessCount struct {
	net.Conn
	o *vlessOutbound
}

func (c *vlessCount) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	c.o.down.Add(int64(n))
	return n, err
}

func (c *vlessCount) Write(b []byte) (int, error) {
	n, err := c.Conn.Write(b)
	c.o.up.Add(int64(n))
	return n, err
}

func newVlessOutbound(p *Profile) (*vlessOutbound, error) {
	l, err := vless.ParseLink(p.Link)
	if err != nil {
		return nil, err
	}
	c, err := vless.New(l.Map, p.dialAddr)
	if err != nil {
		return nil, err
	}
	o := &vlessOutbound{c: c, addr: c.Addr(), done: make(chan struct{})}
	o.ping.Store(-1)
	return o, nil
}

func newHy2Outbound(p *Profile) (*vlessOutbound, error) {
	l, err := vless.ParseHy2Link(p.Link)
	if err != nil {
		return nil, err
	}
	c, err := vless.NewHysteria2(l.Map, p.dialAddr)
	if err != nil {
		return nil, err
	}
	o := &vlessOutbound{c: c, addr: c.Addr(), done: make(chan struct{}), hy2: true}
	o.ping.Store(-1)
	return o, nil
}

// Start checks that the server's port answers and starts the latency measurement (TCP connect time
// to the server, like a ping to it).
func (o *vlessOutbound) Start() error {
	if o.hy2 {
		ms, err := o.rtt(15 * time.Second)
		if err != nil {
			return errors.New(vless.ExplainHy2(err))
		}
		o.ping.Store(ms)
		o.link.Store(true)
		go func() {
			t := time.NewTicker(5 * time.Second)
			defer t.Stop()
			fails := 0
			for {
				select {
				case <-o.done:
					return
				case <-t.C:
					if ms, err := o.rtt(8 * time.Second); err == nil {
						fails = 0
						o.ping.Store(ms)
						o.link.Store(true)
					} else if fails++; fails >= 3 {
						o.ping.Store(-1)
						o.link.Store(false)
					}
				}
			}
		}()
		return nil
	}
	ms, err := o.rtt(8 * time.Second)
	if err != nil {
		return fmt.Errorf("cannot reach the VLESS server %s: %v", o.addr, err)
	}
	// a real handshake (REALITY / TLS / the VLESS header) so a wrong key shows up now, not on the first page
	hctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	hc, herr := o.c.DialTCP(hctx, "1.1.1.1:80")
	cancel()
	if herr != nil && (strings.Contains(herr.Error(), "REALITY") || strings.Contains(herr.Error(), "certificate") || strings.Contains(herr.Error(), "x509")) {
		return errors.New(vless.Explain(herr))
	}
	if hc != nil {
		hc.Close()
	}
	o.ping.Store(ms)
	o.link.Store(true)
	go func() {
		t := time.NewTicker(3 * time.Second)
		defer t.Stop()
		fails := 0
		for {
			select {
			case <-o.done:
				return
			case <-t.C:
				if ms, err := o.rtt(5 * time.Second); err == nil {
					fails = 0
					o.ping.Store(ms)
					o.link.Store(true)
				} else if fails++; fails >= 3 {
					o.ping.Store(-1)
					o.link.Store(false)
				}
			}
		}
	}()
	return nil
}

func (o *vlessOutbound) rtt(timeout time.Duration) (int64, error) {
	if o.hy2 { // no TCP port: time a TCP connect through the server
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		defer cancel()
		start := time.Now()
		c, err := o.c.DialTCP(ctx, "1.1.1.1:80")
		if err != nil {
			return -1, err
		}
		c.Close()
		return max(time.Since(start).Milliseconds(), 1), nil
	}
	start := time.Now()
	c, err := net.DialTimeout("tcp", o.addr, timeout)
	if err != nil {
		return -1, err
	}
	c.Close()
	return max(time.Since(start).Milliseconds(), 1), nil
}

func (o *vlessOutbound) Stop() {
	select {
	case <-o.done:
	default:
		close(o.done)
	}
	o.c.Close()
	o.link.Store(false)
}

func (o *vlessOutbound) DialTCP(hp string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	c, err := o.c.DialTCP(ctx, hp)
	if err != nil {
		return nil, err
	}
	return &vlessCount{Conn: c, o: o}, nil
}

type vlessFlow struct {
	f *vless.Flow
	o *vlessOutbound
}

func (v *vlessFlow) Send(b []byte) error {
	v.o.up.Add(int64(len(b)))
	return v.f.Send(b)
}

func (v *vlessFlow) Recv(t time.Duration) ([]byte, error) {
	b, err := v.f.Recv(t)
	v.o.down.Add(int64(len(b)))
	return b, err
}

func (v *vlessFlow) Close() { v.f.Close() }

func (o *vlessOutbound) OpenUDP(dst netip.AddrPort) (UDPFlow, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	f, err := o.c.OpenUDP(ctx, dst)
	if err != nil {
		return nil, err
	}
	return &vlessFlow{f: f, o: o}, nil
}

func (o *vlessOutbound) UDPEnabled() bool         { return o.c.UDPSupported() }
func (o *vlessOutbound) Counters() (int64, int64) { return o.up.Load(), o.down.Load() }
func (o *vlessOutbound) PingMs() int64            { return o.ping.Load() }
func (o *vlessOutbound) Connected() bool          { return o.link.Load() }
