//go:build windows

package main

import (
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun"

	"ckclient/awg"
)

// awgOutbound is the running AmneziaWG session as the UI sees it. TCP for the dashboard tests is
// dialled by the system: the routes send it through the tunnel.
type awgOutbound struct {
	s    *awg.Session
	dns  string
	mu   sync.Mutex
	ping int64
	stop chan struct{}
}

func (o *awgOutbound) Start() error { return nil }
func (o *awgOutbound) Stop() {
	select {
	case <-o.stop:
	default:
		close(o.stop)
	}
}
func (o *awgOutbound) DialTCP(hostport string) (net.Conn, error) {
	return net.DialTimeout("tcp", hostport, 10*time.Second)
}
func (o *awgOutbound) OpenUDP(netip.AddrPort) (UDPFlow, error) { return nil, net.ErrClosed }
func (o *awgOutbound) UDPEnabled() bool                        { return false }
func (o *awgOutbound) Counters() (up, down int64) {
	rx, tx, _, err := o.s.Stats()
	if err != nil {
		return 0, 0
	}
	return tx, rx
}
func (o *awgOutbound) PingMs() int64 { o.mu.Lock(); defer o.mu.Unlock(); return o.ping }
func (o *awgOutbound) Connected() bool {
	_, _, hs, err := o.s.Stats()
	return err == nil && !hs.IsZero() && time.Since(hs) < 3*time.Minute
}

// measure times a TCP connect through the tunnel every few seconds: the tunnel's DNS server first,
// then a few well-known hosts (the server's network often blocks one of them); the first that
// answers is kept. A refused connection counts: the far end was reached.
func (o *awgOutbound) measure() {
	targets := []string{net.JoinHostPort(o.dns, "53"), "1.1.1.1:80", "8.8.8.8:53", "9.9.9.9:53", "8.8.8.8:443"}
	cur := 0
	try := func(t string) int64 {
		start := time.Now()
		c, err := net.DialTimeout("tcp", t, 2500*time.Millisecond)
		if err == nil {
			c.Close()
		} else if !strings.Contains(err.Error(), "refused") && !strings.Contains(err.Error(), "actively refused") {
			return -1
		}
		return max(time.Since(start).Milliseconds(), 1)
	}
	tick := time.NewTicker(3 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-o.stop:
			return
		case <-tick.C:
			ms := try(targets[cur])
			for i := 1; ms < 0 && i < len(targets); i++ {
				if m := try(targets[(cur+i)%len(targets)]); m >= 0 {
					cur, ms = (cur+i)%len(targets), m
				}
			}
			o.mu.Lock()
			o.ping = ms
			o.mu.Unlock()
		}
	}
}

// startAWG creates the adapter, starts the AmneziaWG engine on it and routes everything through it.
func startAWG(p *Profile, logf func(string, ...any)) (Outbound, func(), error) {
	if !isAdmin() {
		return nil, nil, errors.New("VPN mode needs Administrator rights")
	}
	if err := ensureWintun(logf); err != nil {
		return nil, nil, err
	}
	c, err := awg.Parse(p.Conf)
	if err != nil {
		return nil, nil, fmt.Errorf("AmneziaWG configuration: %w", err)
	}
	srv, err := resolveV4(c.Host())
	if err != nil {
		return nil, nil, fmt.Errorf("resolve %s: %w", c.Host(), err)
	}
	gw, ifidx, err := defaultGateway()
	if err != nil {
		return nil, nil, fmt.Errorf("cannot find default gateway: %w", err)
	}
	logf("AmneziaWG %s: server %s via gateway %s (if %s)", c.Version(), srv, gw, ifidx)
	var addr netip.Prefix
	for _, a := range c.Addresses {
		if a.Addr().Is4() {
			addr = a
			break
		}
	}
	if !addr.IsValid() {
		return nil, nil, errors.New("the configuration has no IPv4 address")
	}

	cleanupStale(logf)
	logf("creating the virtual adapter...")
	tun.WintunTunnelType = "CK Client"
	dev, err := tun.CreateTUN(tunName, c.MTU)
	if err != nil {
		return nil, nil, fmt.Errorf("create adapter: %w", err)
	}
	sess, err := awg.Start(c, dev, netip.MustParseAddr(srv), logf)
	if err != nil {
		dev.Close()
		return nil, nil, err
	}
	var added []route
	cleanup := func() {
		for i := len(added) - 1; i >= 0; i-- {
			r := added[i]
			run("route", "delete", r.dest, "mask", r.mask, r.gw)
		}
		removeNRPT()
		sess.Stop()
		os.Remove(stateFile())
	}
	fail := func(err error) (Outbound, func(), error) { cleanup(); return nil, nil, err }

	// address (the mask of the .conf's prefix; /32 is normal for WireGuard)
	mask := net.IP(net.CIDRMask(addr.Bits(), 32)).String()
	var lastErr error
	for i := 0; i < 15; i++ {
		_, lastErr = run("netsh", "interface", "ipv4", "set", "address", "name="+tunName, "source=static", "address="+addr.Addr().String(), "mask="+mask)
		if lastErr == nil {
			break
		}
		time.Sleep(500 * time.Millisecond)
	}
	if lastErr != nil {
		return fail(fmt.Errorf("set adapter address: %w", lastErr))
	}
	logf("adapter address %s set", addr)
	run("netsh", "interface", "ipv4", "set", "interface", tunName, "metric=1")
	tunIdx := ""
	for i := 0; i < 20 && tunIdx == ""; i++ {
		if ifc, err := net.InterfaceByName(tunName); err == nil {
			tunIdx = strconv.Itoa(ifc.Index)
		} else {
			time.Sleep(300 * time.Millisecond)
		}
	}
	if tunIdx == "" {
		return fail(errors.New("adapter \"" + tunName + "\" did not appear"))
	}

	addRoute := func(r route, extra ...string) error {
		args := append([]string{"add", r.dest, "mask", r.mask, r.gw, "metric", "1"}, extra...)
		if out, err := run("route", args...); err != nil {
			return fmt.Errorf("route add %s: %v %s", r.dest, err, out)
		}
		added = append(added, r)
		os.WriteFile(stateFile(), []byte(srv+"\n"+gw+"\nnrpt\n"), 0o600)
		return nil
	}
	// the AmneziaWG UDP packets themselves must keep using the real network
	if !isLocalIP(srv) {
		if err := addRoute(route{srv, "255.255.255.255", gw}, "if", ifidx); err != nil {
			return fail(err)
		}
	}
	self := addr.Addr().String() // the adapter's own address: an on-link next hop
	full := false
	for _, a := range c.AllowedIPs {
		if a.Addr().Is4() && a.Bits() == 0 {
			full = true
		}
	}
	var routes []route
	if full {
		routes = []route{{"0.0.0.0", "128.0.0.0", self}, {"128.0.0.0", "128.0.0.0", self}}
	} else {
		for _, a := range c.AllowedIPs {
			if a.Addr().Is4() {
				routes = append(routes, route{a.Masked().Addr().String(), net.IP(net.CIDRMask(a.Bits(), 32)).String(), self})
			}
		}
	}
	for _, r := range routes {
		if err := addRoute(r, "if", tunIdx); err != nil {
			return fail(err)
		}
	}
	logf("routes added (%d, server via %s)", len(routes), gw)

	dns := make([]string, 0, len(c.DNS))
	for _, d := range c.DNS {
		if d.Is4() {
			dns = append(dns, d.String())
		}
	}
	if len(dns) == 0 {
		dns = []string{"1.1.1.1", "8.8.8.8"}
	}
	for i, d := range dns {
		if i == 0 {
			run("netsh", "interface", "ipv4", "set", "dnsservers", "name="+tunName, "static", d, "primary", "validate=no")
		} else {
			run("netsh", "interface", "ipv4", "add", "dnsservers", "name="+tunName, d, "index="+strconv.Itoa(i+1), "validate=no")
		}
	}
	if full {
		quoted := make([]string, len(dns))
		for i, d := range dns {
			quoted[i] = "'" + strings.ReplaceAll(d, "'", "") + "'"
		}
		if out, err := run("powershell", "-NoProfile", "-NonInteractive", "-Command",
			"Add-DnsClientNrptRule -Namespace '.' -NameServers "+strings.Join(quoted, ",")+" -Comment 'CKClient'"); err != nil {
			logf("warning: could not force DNS through the tunnel: %v %s", err, out)
		}
	}
	go run("ipconfig", "/flushdns")

	if err := sess.WaitHandshake(20 * time.Second); err != nil {
		return fail(err)
	}
	logf("AmneziaWG handshake done; VPN adapter up")
	o := &awgOutbound{s: sess, dns: dns[0], ping: -1, stop: make(chan struct{})}
	go o.measure()
	go selfTest(o, logf)
	return o, cleanup, nil
}
