package ckcore

import (
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"sync"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun"

	"ckclient/awg"
)

// ---- AmneziaWG: the engine's packet path is the AmneziaWG device itself (no user-space TCP/IP
// stack): packets from the device go to the app (sink), packets from the app go into the device.

// awgTun is the tun.Device of the AmneziaWG engine, fed by InputPacket and drained to the sink.
type awgTun struct {
	in     chan []byte
	sink   PacketSink
	mtu    int
	events chan tun.Event
	done   chan struct{}
	once   sync.Once
}

func newAWGTun(sink PacketSink, mtu int) *awgTun {
	t := &awgTun{in: make(chan []byte, 1024), sink: sink, mtu: mtu, events: make(chan tun.Event, 1), done: make(chan struct{})}
	t.events <- tun.EventUp
	return t
}

func (t *awgTun) File() *os.File           { return nil }
func (t *awgTun) MTU() (int, error)        { return t.mtu, nil }
func (t *awgTun) Name() (string, error)    { return "ckawg", nil }
func (t *awgTun) Events() <-chan tun.Event { return t.events }
func (t *awgTun) BatchSize() int           { return 1 }

func (t *awgTun) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	select {
	case p := <-t.in:
		sizes[0] = copy(bufs[0][offset:], p)
		return 1, nil
	case <-t.done:
		return 0, os.ErrClosed
	}
}

func (t *awgTun) Write(bufs [][]byte, offset int) (int, error) {
	for _, b := range bufs {
		if p := b[offset:]; len(p) > 0 {
			t.sink.WritePacket(append([]byte(nil), p...))
		}
	}
	return len(bufs), nil
}

func (t *awgTun) Close() error {
	t.once.Do(func() { close(t.done); close(t.events) })
	return nil
}

// awgOut reports the session to the status ticker. Flows cannot be dialled through the tunnel from
// here (the engine process is excluded from the VPN and has no user-space stack in this mode).
type awgOut struct{ s *awg.Session }

func (o *awgOut) dialTCP(string) (net.Conn, error) {
	return nil, errors.New("not available in AmneziaWG mode")
}
func (o *awgOut) openUDP(netip.AddrPort) (flow, error) { return nil, errors.New("not available") }
func (o *awgOut) udpEnabled() bool                     { return false }
func (o *awgOut) stop()                                { o.s.Stop() }
func (o *awgOut) counters() (up, down, pingMs int64, link bool) {
	rx, tx, hs, err := o.s.Stats()
	if err != nil {
		return 0, 0, -1, false
	}
	return tx, rx, -1, !hs.IsZero() && time.Since(hs) < 3*time.Minute
}

func (e *Engine) startAWG() error {
	c, err := awg.Parse(e.p.Conf)
	if err != nil {
		return fmt.Errorf("AmneziaWG configuration: %w", err)
	}
	var ep netip.Addr
	if e.p.DialAddr != "" { // the app resolved the name before the VPN existed
		ep, err = netip.ParseAddr(e.p.DialAddr)
	} else {
		var ips []net.IP
		if ips, err = net.LookupIP(c.Host()); err == nil {
			for _, ip := range ips {
				if a, ok := netip.AddrFromSlice(ip); ok {
					ep = a.Unmap()
					if ep.Is4() {
						break
					}
				}
			}
		}
	}
	if err != nil || !ep.IsValid() {
		return fmt.Errorf("cannot resolve %s: %v", c.Host(), err)
	}
	e.logf("AmneziaWG %s to %s (%s), obfuscation: %d keys", c.Version(), c.Endpoint, ep, len(c.Obf))
	t := newAWGTun(e.sink, c.MTU)
	s, err := awg.Start(c, t, ep, e.logf)
	if err != nil {
		t.Close()
		return err
	}
	if err := s.WaitHandshake(20 * time.Second); err != nil {
		s.Stop()
		return err
	}
	e.atun, e.out = t, &awgOut{s: s}
	e.logf("AmneziaWG handshake done")
	return nil
}
