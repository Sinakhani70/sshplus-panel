package ckcore

import (
	"errors"
	"net"
	"net/netip"
	"time"

	"ckclient/snell"
)

// outbound is where the flows of the virtual interface go: an SSH tunnel
// (TCP via direct-tcpip, UDP via UDPGW) or a Snell server.
type outbound interface {
	dialTCP(hostport string) (net.Conn, error)
	openUDP(dst netip.AddrPort) (flow, error)
	udpEnabled() bool
	stop()
	counters() (up, down, pingMs int64, link bool)
}

// flow is one UDP flow to one destination.
type flow interface {
	Send([]byte) error
	Recv(time.Duration) ([]byte, error)
	Close()
}

// ---- SSH ----

func (t *tunnel) udpEnabled() bool { return t.p.UdpgwEnabled }

func (t *tunnel) openUDP(dst netip.AddrPort) (flow, error) {
	if !t.p.UdpgwEnabled {
		return nil, errors.New("udpgw is off")
	}
	return t.gw.Open(dst)
}

func (t *tunnel) stop() { t.shutdown() }

func (t *tunnel) counters() (int64, int64, int64, bool) {
	return t.up.Load(), t.down.Load(), t.ping.Load(), t.connected.Load()
}

// ---- Snell ----

type snellOut struct{ c *snell.Client }

func newSnellOut(p *profile, logf func(string, ...any)) *snellOut {
	cfg := snell.Config{Host: p.Host, Port: p.Port, DialAddr: p.DialAddr, PSK: p.PSK, Obfs: p.Obfs, ObfsHost: p.ObfsHost, Version: p.SnellVersion}
	return &snellOut{c: snell.NewClient(cfg, p.PingTarget, logf)}
}

func (s *snellOut) start() error                        { return s.c.Start() }
func (s *snellOut) dialTCP(hp string) (net.Conn, error) { return s.c.DialTCP(hp) }
func (s *snellOut) udpEnabled() bool                    { return s.c.UDPEnabled() }
func (s *snellOut) stop()                               { s.c.Stop() }
func (s *snellOut) openUDP(dst netip.AddrPort) (flow, error) {
	f, err := s.c.OpenUDP(dst)
	if err != nil {
		return nil, err
	}
	return f, nil
}
func (s *snellOut) counters() (int64, int64, int64, bool) {
	return s.c.Up(), s.c.Down(), s.c.PingMs(), s.c.Connected()
}
