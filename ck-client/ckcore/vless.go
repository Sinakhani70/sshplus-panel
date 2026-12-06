package ckcore

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"time"

	"ckclient/vless"
)

// vlessOut sends the engine's flows through a VLESS account (mihomo outbound).
type vlessOut struct {
	c        *vless.Client
	addr     string
	up, down atomic.Int64
	ping     atomic.Int64
	link     atomic.Bool
	done     chan struct{}
	hy2      bool // Hysteria 2: QUIC over UDP, so the server's TCP port says nothing
}

type vcount struct {
	net.Conn
	o *vlessOut
}

func (c *vcount) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	c.o.down.Add(int64(n))
	return n, err
}

func (c *vcount) Write(b []byte) (int, error) {
	n, err := c.Conn.Write(b)
	c.o.up.Add(int64(n))
	return n, err
}

func newVlessOut(p *profile) (*vlessOut, error) {
	l, err := vless.ParseLink(p.Link)
	if err != nil {
		return nil, err
	}
	c, err := vless.New(l.Map, p.DialAddr)
	if err != nil {
		return nil, err
	}
	o := &vlessOut{c: c, addr: c.Addr(), done: make(chan struct{})}
	o.ping.Store(-1)
	return o, nil
}

func newHy2Out(p *profile) (*vlessOut, error) {
	l, err := vless.ParseHy2Link(p.Link)
	if err != nil {
		return nil, err
	}
	c, err := vless.NewHysteria2(l.Map, p.DialAddr)
	if err != nil {
		return nil, err
	}
	o := &vlessOut{c: c, addr: c.Addr(), done: make(chan struct{}), hy2: true}
	o.ping.Store(-1)
	return o, nil
}

// start checks that the server's port answers and starts the latency measurement.
func (o *vlessOut) start() error {
	if o.hy2 {
		return o.startHy2()
	}
	ms, err := o.rtt(8 * time.Second)
	if err != nil {
		return fmt.Errorf("cannot reach the VLESS server %s: %v", o.addr, err)
	}
	// a real handshake (REALITY / TLS / the VLESS header) so a wrong key shows up now, not on the first page
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	c, err := o.c.DialTCP(ctx, "1.1.1.1:80")
	cancel()
	if err != nil && (strings.Contains(err.Error(), "REALITY") || strings.Contains(err.Error(), "certificate") || strings.Contains(err.Error(), "x509")) {
		return errors.New(vless.Explain(err))
	}
	if c != nil {
		c.Close()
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

// startHy2 opens the QUIC session with a real request, so a wrong password, certificate or a blocked
// UDP port shows now, and then measures the latency like the ping loop of VLESS does.
func (o *vlessOut) startHy2() error {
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

// rtt is the TCP connect time to the server (what a ping to it shows). Hysteria 2 has no TCP port:
// there it is the time of a TCP connect through the server to a public address (about the round trip
// to the server plus the server's own hop).
func (o *vlessOut) rtt(timeout time.Duration) (int64, error) {
	if o.hy2 {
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

func (o *vlessOut) dialTCP(hp string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	c, err := o.c.DialTCP(ctx, hp)
	if err != nil {
		return nil, err
	}
	return &vcount{Conn: c, o: o}, nil
}

type vflow struct {
	f *vless.Flow
	o *vlessOut
}

func (v *vflow) Send(b []byte) error {
	v.o.up.Add(int64(len(b)))
	return v.f.Send(b)
}

func (v *vflow) Recv(t time.Duration) ([]byte, error) {
	b, err := v.f.Recv(t)
	v.o.down.Add(int64(len(b)))
	return b, err
}

func (v *vflow) Close() { v.f.Close() }

func (o *vlessOut) openUDP(dst netip.AddrPort) (flow, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	f, err := o.c.OpenUDP(ctx, dst)
	if err != nil {
		return nil, err
	}
	return &vflow{f: f, o: o}, nil
}

func (o *vlessOut) udpEnabled() bool { return o.c.UDPSupported() }

func (o *vlessOut) stop() {
	select {
	case <-o.done:
	default:
		close(o.done)
	}
	o.c.Close()
}

func (o *vlessOut) counters() (int64, int64, int64, bool) {
	return o.up.Load(), o.down.Load(), o.ping.Load(), o.link.Load()
}
