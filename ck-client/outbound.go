package main

import (
	"net"
	"net/netip"
	"time"

	"ckclient/snell"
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
