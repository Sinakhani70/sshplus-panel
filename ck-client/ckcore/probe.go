package ckcore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun/netstack"

	"ckclient/awg"
	"ckclient/vless"
)

// ProbeResult is the answer of one profile to "Ping all".
type ProbeResult struct {
	Index int    `json:"i"`
	Name  string `json:"name"`
	Proto string `json:"proto"`         // what the profile is: "SSH", "Snell v5 http", "VLESS reality", "WireGuard", "Hysteria2" ...
	OK    bool   `json:"ok"`            // the server answered
	Ms    int64  `json:"ms"`            // round trip, when OK
	How   string `json:"how"`           // what was measured: "tcp" | "handshake" | "session"
	Err   string `json:"err,omitempty"` // why not, when !OK
}

// ProbeStream measures every profile of the JSON array (the apps' profile format) without connecting
// them, several at a time, and calls emit with one ProbeResult JSON line as each one finishes.
//
//	SSH, Snell, VLESS   TCP connect time to the server (what a ping shows)
//	WireGuard/AmneziaWG a real handshake on a private user-space tunnel (needs the right keys; it does
//	                    not touch the device's network). A server accepts one device per key: the
//	                    probe talks to it as that device for a moment.
//	Hysteria 2          a QUIC session with a real request through the server (checks the password)
func ProbeStream(profilesJSON string, emit func(line string)) error {
	var ps []*profile
	if err := json.Unmarshal([]byte(profilesJSON), &ps); err != nil {
		return fmt.Errorf("bad profiles: %w", err)
	}
	var wg sync.WaitGroup
	sem := make(chan struct{}, 6)
	var mu sync.Mutex
	for i, p := range ps {
		if p == nil {
			continue
		}
		p.applyDefaults()
		wg.Add(1)
		go func(i int, p *profile) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			r := probeOne(p)
			r.Index = i
			b, _ := json.Marshal(r)
			mu.Lock()
			emit(string(b))
			mu.Unlock()
		}(i, p)
	}
	wg.Wait()
	return nil
}

// ProbeAll is ProbeStream collected into a JSON array in the order of the input.
func ProbeAll(profilesJSON string) (string, error) {
	var out []ProbeResult
	var mu sync.Mutex
	err := ProbeStream(profilesJSON, func(line string) {
		var r ProbeResult
		if json.Unmarshal([]byte(line), &r) == nil {
			mu.Lock()
			out = append(out, r)
			mu.Unlock()
		}
	})
	if err != nil {
		return "", err
	}
	// order by index
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j].Index < out[j-1].Index; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	b, _ := json.Marshal(out)
	return string(b), nil
}

func short(err error) string {
	s := err.Error()
	if i := strings.Index(s, " - "); i > 0 { // the explanations after " - " are for the connect screen
		s = s[:i]
	}
	if len(s) > 120 {
		s = s[:120]
	}
	return s
}

func protoName(p *profile) string {
	switch {
	case p.isHY2():
		if l, err := vless.ParseHy2Link(p.Link); err == nil {
			return vless.Hy2Tag(l)
		}
		return "Hysteria2"
	case p.isVLESS():
		if l, err := vless.ParseLink(p.Link); err == nil {
			return l.Tag()
		}
		return "VLESS"
	case p.isAWG():
		if c, err := awg.Parse(p.Conf); err == nil {
			return c.Protocol()
		}
		return "WireGuard"
	case p.isSnell():
		v := p.SnellVersion
		if v < 1 || v > 5 {
			v = 5
		}
		t := fmt.Sprintf("Snell v%d", v)
		if p.Obfs != "" {
			t += " " + p.Obfs
		}
		return t
	}
	if p.Transport == "tls" {
		return "SSH + TLS"
	}
	return "SSH"
}

func probeOne(p *profile) ProbeResult {
	r := ProbeResult{Name: p.Name, Proto: protoName(p), How: "tcp"}
	var ms int64
	var err error
	switch {
	case p.isHY2():
		r.How = "session"
		ms, err = probeHy2(p)
	case p.isAWG():
		r.How = "handshake"
		ms, err = probeAWG(p)
	default:
		ms, err = probeTCP(p)
	}
	if err != nil {
		r.Err = short(err)
		return r
	}
	r.OK, r.Ms = true, ms
	return r
}

// probeTCP times a TCP connect to the server (the name is resolved first and not counted).
func probeTCP(p *profile) (int64, error) {
	if p.Host == "" || p.Port == 0 {
		return 0, errors.New("no server address")
	}
	ip := p.DialAddr
	if ip == "" {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		ips, err := net.DefaultResolver.LookupIPAddr(ctx, p.Host)
		if err != nil || len(ips) == 0 {
			return 0, errors.New("cannot resolve " + p.Host)
		}
		ip = ips[0].IP.String()
		for _, a := range ips { // IPv4 first
			if a.IP.To4() != nil {
				ip = a.IP.String()
				break
			}
		}
	}
	start := time.Now()
	c, err := net.DialTimeout("tcp", net.JoinHostPort(ip, strconv.Itoa(p.Port)), 6*time.Second)
	if err != nil {
		return 0, err
	}
	c.Close()
	return max(time.Since(start).Milliseconds(), 1), nil
}

func probeHy2(p *profile) (int64, error) {
	o, err := newHy2Out(p)
	if err != nil {
		return 0, err
	}
	defer o.c.Close()
	ms, err := o.rtt(10 * time.Second)
	if err != nil {
		return 0, errors.New(vless.ExplainHy2(err))
	}
	return ms, nil
}

// probeAWG runs the engine on a private user-space tunnel just long enough for the handshake.
func probeAWG(p *profile) (int64, error) {
	c, err := awg.Parse(p.Conf)
	if err != nil {
		return 0, err
	}
	host := c.Host()
	var ep netip.Addr
	if a, err := netip.ParseAddr(host); err == nil {
		ep = a
	} else if a, err := netip.ParseAddr(p.DialAddr); err == nil { // the app resolved the name (Android: the engine has no DNS)
		ep = a
	} else {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip4", host)
		if err != nil || len(ips) == 0 {
			return 0, errors.New("cannot resolve " + host)
		}
		ep = ips[0]
	}
	local := netip.MustParseAddr("10.255.255.2")
	if len(c.Addresses) > 0 {
		local = c.Addresses[0].Addr()
	}
	mtu := c.MTU
	if mtu < 576 {
		mtu = 1280
	}
	td, _, err := netstack.CreateNetTUN([]netip.Addr{local}, nil, mtu)
	if err != nil {
		return 0, err
	}
	if c.Keepalive == 0 || c.Keepalive > 1 {
		c.Keepalive = 1 // a keepalive makes the device start the handshake at once, without any traffic
	}
	start := time.Now()
	sess, err := awg.Start(c, td, ep, nil)
	if err != nil {
		return 0, err
	}
	defer sess.Stop()
	deadline := start.Add(8 * time.Second)
	for time.Now().Before(deadline) { // polled finely: the number is shown as a ping
		if _, _, hs, err := sess.Stats(); err == nil && !hs.IsZero() {
			return max(time.Since(start).Milliseconds(), 1), nil
		}
		time.Sleep(15 * time.Millisecond)
	}
	return 0, errors.New("no handshake: the server did not answer (wrong key, port closed or UDP blocked)")
}
