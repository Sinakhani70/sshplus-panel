package ckcore

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun"
	"github.com/xjasonlyu/tun2socks/v2/core"
	"github.com/xjasonlyu/tun2socks/v2/core/adapter"
	"github.com/xjasonlyu/tun2socks/v2/core/device/iobased"
	"github.com/xjasonlyu/tun2socks/v2/core/option"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"ckclient/awg"
)

// ---- AmneziaWG: the engine's packet path is the AmneziaWG device itself (no user-space TCP/IP
// stack): packets from the device go to the app (sink), packets from the app go into the device.

// awgTun is the tun.Device of the AmneziaWG engine, fed by InputPacket and drained to the sink.
type awgTun struct {
	in      chan []byte
	own     chan []byte // packets of the engine's own stack (dashboard tests, ping), towards the tunnel
	stackIn chan []byte // packets from the tunnel that belong to the engine's own stack
	sink    PacketSink
	mtu     int
	events  chan tun.Event
	done    chan struct{}
	once    sync.Once
}

func newAWGTun(sink PacketSink, mtu int) *awgTun {
	t := &awgTun{in: make(chan []byte, 1024), own: make(chan []byte, 256), stackIn: make(chan []byte, 256), sink: sink, mtu: mtu, events: make(chan tun.Event, 1), done: make(chan struct{})}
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
	case p := <-t.own:
		sizes[0] = copy(bufs[0][offset:], p)
		return 1, nil
	case <-t.done:
		return 0, os.ErrClosed
	}
}

func (t *awgTun) Write(bufs [][]byte, offset int) (int, error) {
	for _, b := range bufs {
		p := b[offset:]
		if len(p) == 0 {
			continue
		}
		if isOwnFlow(p) {
			select {
			case t.stackIn <- append([]byte(nil), p...):
			default:
			}
			continue
		}
		t.sink.WritePacket(append([]byte(nil), p...))
	}
	return len(bufs), nil
}

func (t *awgTun) Close() error {
	t.once.Do(func() { close(t.done); close(t.events) })
	return nil
}

// The engine process is outside the VPN, so the dashboard tests cannot simply dial: the engine
// runs a small user-space TCP/IP stack of its own on the tunnel's address, using only source ports
// from ownPortLo upward. Packets coming out of the tunnel to such a port belong to that stack, all
// others go to the phone (Android's ephemeral ports end at 60999).
const (
	ownPortLo = 61000
	ownPortHi = 65000
)

func isOwnFlow(p []byte) bool {
	if len(p) < 24 || p[0]>>4 != 4 || (p[9] != 6 && p[9] != 17) {
		return false
	}
	ihl := int(p[0]&15) * 4
	if len(p) < ihl+4 {
		return false
	}
	dport := int(p[ihl+2])<<8 | int(p[ihl+3])
	return dport >= ownPortLo && dport <= ownPortHi
}

// ownStack is the engine's own user-space TCP/IP stack on the tunnel (see ownPortLo).
type ownStack struct {
	st     *stack.Stack
	ep     *iobased.Endpoint
	dev    *memDev
	ip     tcpip.Address
	dns    netip.Addr
	port   atomic.Uint32
	closed chan struct{}
	once   sync.Once
}

type sinkFunc func([]byte)

func (f sinkFunc) WritePacket(p []byte) { f(p) }

type noopHandler struct{}

func (noopHandler) HandleTCP(c adapter.TCPConn) { c.Close() }
func (noopHandler) HandleUDP(c adapter.UDPConn) { c.Close() }

func newOwnStack(t *awgTun, c *awg.Config) (*ownStack, error) {
	var ip4 netip.Addr
	for _, a := range c.Addresses {
		if a.Addr().Is4() {
			ip4 = a.Addr()
			break
		}
	}
	if !ip4.IsValid() {
		return nil, errors.New("no IPv4 tunnel address")
	}
	o := &ownStack{ip: tcpip.AddrFrom4(ip4.As4()), dns: netip.MustParseAddr("1.1.1.1"), closed: make(chan struct{})}
	for _, d := range c.DNS {
		if d.Is4() {
			o.dns = d
			break
		}
	}
	o.port.Store(ownPortLo)
	o.dev = &memDev{in: make(chan []byte, 256), done: make(chan struct{}), sink: sinkFunc(func(p []byte) {
		select {
		case t.own <- p:
		default:
		}
	})}
	go func() {
		for {
			select {
			case p := <-t.stackIn:
				select {
				case o.dev.in <- p:
				default:
				}
			case <-o.closed:
				return
			}
		}
	}()
	mtu := uint32(c.MTU)
	ep, err := iobased.New(o.dev, mtu, 0)
	if err != nil {
		return nil, err
	}
	st, err := core.CreateStack(&core.Config{
		LinkEndpoint:     ep,
		TransportHandler: noopHandler{},
		Options: []option.Option{
			option.WithTCPSendBufferSizeRange(4<<10, 64<<10, 256<<10),
			option.WithTCPReceiveBufferSizeRange(4<<10, 64<<10, 256<<10),
		},
	})
	if err != nil {
		ep.Close()
		return nil, err
	}
	o.ep, o.st = ep, st
	return o, nil
}

func (o *ownStack) close() {
	o.once.Do(func() {
		close(o.closed)
		o.dev.close()
		o.st.Close()
		o.ep.Close()
	})
}

func (o *ownStack) local() tcpip.FullAddress {
	p := o.port.Add(1)
	if p > ownPortHi {
		o.port.Store(ownPortLo)
		p = ownPortLo
	}
	return tcpip.FullAddress{Addr: o.ip, Port: uint16(p)}
}

func (o *ownStack) dialIP(ctx context.Context, ip netip.Addr, port uint16) (net.Conn, error) {
	if !ip.Is4() {
		return nil, errors.New("IPv4 only")
	}
	return gonet.DialTCPWithBind(ctx, o.st, o.local(), tcpip.FullAddress{Addr: tcpip.AddrFrom4(ip.As4()), Port: port}, ipv4.ProtocolNumber)
}

// dial opens host:port through the tunnel; names are resolved with the tunnel's DNS server.
func (o *ownStack) dial(hostport string) (net.Conn, error) {
	host, ps, err := net.SplitHostPort(hostport)
	if err != nil {
		return nil, err
	}
	port, err := strconv.Atoi(ps)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	ip, err := netip.ParseAddr(host)
	if err != nil {
		r := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			if strings.HasPrefix(network, "tcp") {
				return o.dialIP(ctx, o.dns, 53)
			}
			return gonet.DialUDP(o.st, &tcpip.FullAddress{Addr: o.ip, Port: o.local().Port}, &tcpip.FullAddress{Addr: tcpip.AddrFrom4(o.dns.As4()), Port: 53}, ipv4.ProtocolNumber)
		}}
		addrs, err := r.LookupNetIP(ctx, "ip4", host)
		if err != nil || len(addrs) == 0 {
			return nil, fmt.Errorf("resolve %s: %v", host, err)
		}
		ip = addrs[0]
	}
	return o.dialIP(ctx, ip, uint16(port))
}

// awgOut reports the session to the status ticker and dials through the engine's own stack.
type awgOut struct {
	s    *awg.Session
	own  *ownStack
	ping atomic.Int64
	done chan struct{}
}

func (o *awgOut) dialTCP(hp string) (net.Conn, error)  { return o.own.dial(hp) }
func (o *awgOut) openUDP(netip.AddrPort) (flow, error) { return nil, errors.New("not available") }
func (o *awgOut) udpEnabled() bool                     { return false }
func (o *awgOut) stop() {
	select {
	case <-o.done:
	default:
		close(o.done)
	}
	o.own.close()
	o.s.Stop()
}
func (o *awgOut) counters() (up, down, pingMs int64, link bool) {
	rx, tx, hs, err := o.s.Stats()
	if err != nil {
		return 0, 0, -1, false
	}
	return tx, rx, o.ping.Load(), !hs.IsZero() && time.Since(hs) < 3*time.Minute
}

// measure: the time of a TCP connect through the tunnel. The tunnel's DNS server is tried first,
// then a few well-known hosts (a server's network often blocks one of them, for example 1.1.1.1:53
// or :443); the first one that answers is kept until it stops answering. A refused connection is
// an answer too: the far end was reached.
func (o *awgOut) measure() {
	targets := []netip.AddrPort{
		netip.AddrPortFrom(o.own.dns, 53),
		netip.MustParseAddrPort("1.1.1.1:80"),
		netip.MustParseAddrPort("8.8.8.8:53"),
		netip.MustParseAddrPort("9.9.9.9:53"),
		netip.MustParseAddrPort("8.8.8.8:443"),
	}
	cur := 0
	try := func(t netip.AddrPort) int64 {
		start := time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 2500*time.Millisecond)
		defer cancel()
		c, err := o.own.dialIP(ctx, t.Addr(), t.Port())
		if err == nil {
			c.Close()
		} else if !strings.Contains(err.Error(), "refused") {
			return -1
		}
		return max(time.Since(start).Milliseconds(), 1)
	}
	tick := time.NewTicker(3 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-o.done:
			return
		case <-tick.C:
			ms := try(targets[cur])
			for i := 1; ms < 0 && i < len(targets); i++ {
				if m := try(targets[(cur+i)%len(targets)]); m >= 0 {
					cur, ms = (cur+i)%len(targets), m
				}
			}
			o.ping.Store(ms)
		}
	}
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
	own, err := newOwnStack(t, c)
	if err != nil {
		s.Stop()
		return fmt.Errorf("own stack: %w", err)
	}
	o := &awgOut{s: s, own: own, done: make(chan struct{})}
	o.ping.Store(-1)
	go o.measure()
	e.atun, e.out = t, o
	e.logf("AmneziaWG handshake done")
	return nil
}
