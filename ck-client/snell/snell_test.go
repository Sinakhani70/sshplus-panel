package snell

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"testing"
	"time"
)

type testServer struct {
	ln    net.Listener
	psk   string
	remap map[string]string
}

func startServer(t *testing.T, psk string, remap map[string]string) *testServer {
	return startServerV(t, psk, 5, remap)
}

func startServerV(t *testing.T, psk string, version int, remap map[string]string) *testServer {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	s := &testServer{ln: ln, psk: psk, remap: remap}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go ServeVersion(c, psk, version, func(hp string) string {
				if m, ok := remap[hp]; ok {
					return m
				}
				return hp
			})
		}
	}()
	return s
}

func (s *testServer) port() int { return s.ln.Addr().(*net.TCPAddr).Port }

func echoTCP(t *testing.T) string {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { io.Copy(c, c); c.Close() }()
		}
	}()
	return ln.Addr().String()
}

func TestTCPRoundTripAndBigTransfer(t *testing.T) {
	echo := echoTCP(t)
	srv := startServer(t, "0123456789abcdef", map[string]string{"10.9.9.9:80": echo})
	cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef"}
	var ctr Counters
	c, err := cfg.DialTCP(context.Background(), &ctr, "10.9.9.9:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()

	msg := bytes.Repeat([]byte("snell-"), 20000) // 120 KB: crosses many records and the padding/limit logic
	go c.Write(msg)
	got := make([]byte, len(msg))
	c.SetReadDeadline(time.Now().Add(10 * time.Second))
	if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, msg) {
		t.Fatalf("echo mismatch: %v", err)
	}
	if ctr.Up.Load() < int64(len(msg)) || ctr.Down.Load() < int64(len(msg)) {
		t.Fatalf("counters %d/%d", ctr.Up.Load(), ctr.Down.Load())
	}
}

func TestWrongPSKNeverConnects(t *testing.T) {
	echo := echoTCP(t)
	srv := startServer(t, "0123456789abcdef", map[string]string{"10.9.9.9:80": echo})
	cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "wrong-wrong-wrong"}
	c, err := cfg.DialTCP(context.Background(), nil, "10.9.9.9:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(3 * time.Second))
	if err := c.WaitReady(); err == nil {
		t.Fatal("a wrong PSK must not get a reply")
	}
}

func TestServerErrorReply(t *testing.T) {
	srv := startServer(t, "0123456789abcdef", nil)
	cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef"}
	c, err := cfg.DialTCP(context.Background(), nil, "127.0.0.1:1") // nothing listens there
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(3 * time.Second))
	if err := c.WaitReady(); err == nil || !strings.Contains(err.Error(), "fail") {
		t.Fatalf("want the server's error, got %v", err)
	}
}

func TestUDPOverTCP(t *testing.T) {
	srv := startServer(t, "0123456789abcdef", nil)
	cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef"}
	u, err := cfg.DialUDP(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer u.Close()
	for _, dst := range []string{"8.8.8.8:53", "[2001:4860:4860::8888]:443"} {
		ap := netip.MustParseAddrPort(dst)
		if err := u.WriteTo([]byte("hello "+dst), ap); err != nil {
			t.Fatal(err)
		}
		u.SetReadDeadline(time.Now().Add(3 * time.Second))
		p, src, err := u.ReadFrom()
		if err != nil || src != ap || string(p) != "hello "+dst {
			t.Fatalf("%s: %q %v %v", dst, p, src, err)
		}
	}
}

func TestParseSurge(t *testing.T) {
	ps, err := ParseSurge("[Proxy]\nCK-Snell = snell, 155.103.69.51, 20443, psk=Abc123Abc123Abc123, version=5, obfs=tls\n# comment\nOther = ss, 1.1.1.1, 1\n")
	if err != nil || len(ps) != 1 {
		t.Fatal(err, ps)
	}
	p := ps[0]
	if p.Name != "CK-Snell" || p.Host != "155.103.69.51" || p.Port != 20443 || p.PSK != "Abc123Abc123Abc123" || p.Version != 5 || p.Obfs != "tls" {
		t.Fatalf("%+v", p)
	}
	ps, err = ParseSurge(`n = snell, example.com, 443, psk="k k", version=4, obfs=http, obfs-host=cdn.example.com, tfo=true`)
	if err != nil || ps[0].Obfs != "http" || ps[0].ObfsHost != "cdn.example.com" || ps[0].PSK != "k k" || ps[0].Version != 4 {
		t.Fatal(err, ps)
	}
	for _, bad := range []string{"", "x = snell, h, 99999, psk=a", "x = snell, h, 1", "hello", "x = snell, h, 1, psk=a, obfs=weird"} {
		if _, err := ParseSurge(bad); err == nil {
			t.Errorf("%q should fail", bad)
		}
	}
}

func TestParseVersions(t *testing.T) {
	for v := 1; v <= 5; v++ {
		ps, err := ParseSurge("n = snell, h, 1000, psk=abcdefabcdefabcd, version=" + strconv.Itoa(v))
		if err != nil || ps[0].Version != v {
			t.Fatalf("v%d: %v %+v", v, err, ps)
		}
	}
	ps, _ := ParseSurge("n = snell, h, 1000, psk=abcdefabcdefabcd") // like Surge and mihomo: no version means 1
	if ps[0].Version != 1 {
		t.Fatalf("default version %d", ps[0].Version)
	}
	for _, v := range []string{"6", "9", "0"} {
		if _, err := ParseSurge("n = snell, h, 1000, psk=abcdefabcdefabcd, version=" + v); err == nil {
			t.Errorf("version %s should be refused", v)
		}
	}
	if _, err := ParseSurge("n = snell, h, 1000, psk=abcdefabcdefabcd, version=6"); err == nil || !strings.Contains(err.Error(), "v6") {
		t.Errorf("v6 should say it is not supported yet, got %v", err)
	}
}

const clashYAML = `
port: 7890
proxies:
  - name: "snell-v3"
    type: snell
    server: 203.0.113.7
    port: 443
    psk: s3cretpsk
    version: 3
    obfs-opts:
      mode: tls
      host: example.com
  - {name: snell-v5, type: snell, server: snell.example.org, port: "20443", psk: abcdefabcdefabcd, version: 5}
  - name: other
    type: ss
    server: 1.1.1.1
    port: 8388
  - name: bad
    type: snell
    server: 1.2.3.4
    port: 99999
    psk: x
proxy-groups:
  - name: g
    type: select
    proxies: [snell-v3]
`

func TestParseYAML(t *testing.T) {
	ps, err := ParseYAML([]byte(clashYAML))
	if err != nil || len(ps) != 2 {
		t.Fatalf("%v %+v", err, ps)
	}
	a, b := ps[0], ps[1]
	if a.Name != "snell-v3" || a.Host != "203.0.113.7" || a.Port != 443 || a.PSK != "s3cretpsk" || a.Version != 3 || a.Obfs != "tls" || a.ObfsHost != "example.com" {
		t.Fatalf("%+v", a)
	}
	if b.Name != "snell-v5" || b.Port != 20443 || b.Version != 5 || b.Obfs != "" {
		t.Fatalf("%+v", b)
	}
	// a bare list, default version 1
	ps, err = ParseYAML([]byte("- {type: snell, server: h, port: 1000, psk: k}\n"))
	if err != nil || ps[0].Version != 1 || ps[0].Name == "" {
		t.Fatalf("%v %+v", err, ps)
	}
	for _, bad := range []string{"", "just text", "proxies: []", "proxies:\n  - {type: ss, server: h, port: 1}", "proxies:\n  - {type: snell, server: h, port: 1, psk: k, version: 6}"} {
		if _, err := ParseYAML([]byte(bad)); err == nil {
			t.Errorf("%q should fail", bad)
		}
	}
}

func TestParseMixed(t *testing.T) {
	ps, err := Parse(clashYAML)
	if err != nil || len(ps) != 2 {
		t.Fatalf("%v %+v", err, ps)
	}
	ps, err = Parse("CK-Snell = snell, 1.2.3.4, 20443, psk=Abc123Abc123Abc123, version=5")
	if err != nil || len(ps) != 1 {
		t.Fatalf("%v %+v", err, ps)
	}
	if _, err := Parse("nothing to see"); err == nil {
		t.Fatal("expected an error")
	}
}

func TestStartAcceptsServerErrorReply(t *testing.T) {
	// the probe target is unreachable: the server answers with an error reply, which still proves PSK/obfs are right
	srv := startServer(t, "0123456789abcdef", map[string]string{"1.1.1.1:443": "127.0.0.1:1"})
	c := NewClient(Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef", Version: 5}, "off", t.Logf)
	if err := c.Start(); err != nil {
		t.Fatalf("a server error reply must count as reachable: %v", err)
	}
	c.Stop()
}

func TestStartExplainsRefusedPort(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close() // nothing listens any more
	err := NewClient(Config{Host: "127.0.0.1", Port: port, PSK: "0123456789abcdef"}, "off", nil).Start()
	if err == nil || !strings.Contains(err.Error(), "not running") {
		t.Fatalf("want advice about a stopped service, got %v", err)
	}
}

func TestAllVersionsTCP(t *testing.T) {
	echo := echoTCP(t)
	for v := 1; v <= 5; v++ {
		srv := startServerV(t, "0123456789abcdef", v, map[string]string{"10.9.9.9:80": echo})
		cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef", Version: v}
		c, err := cfg.DialTCP(context.Background(), nil, "10.9.9.9:80")
		if err != nil {
			t.Fatalf("v%d: %v", v, err)
		}
		msg := bytes.Repeat([]byte("v-"+strconv.Itoa(v)+"-"), 30000) // ~150 KB over many chunks / records
		go c.Write(msg)
		got := make([]byte, len(msg))
		c.SetReadDeadline(time.Now().Add(10 * time.Second))
		if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, msg) {
			t.Fatalf("v%d echo: %v", v, err)
		}
		c.Close()
		// a client of another encryption generation must not be understood by this server
		group := func(x int) int {
			switch {
			case x == 1:
				return 1
			case x <= 3:
				return 2
			}
			return 3
		}
		for other := 1; other <= 5; other++ {
			if group(other) == group(v) {
				continue
			}
			bad := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef", Version: other}
			bc, err := bad.DialTCP(context.Background(), nil, "10.9.9.9:80")
			if err != nil {
				continue
			}
			bc.SetReadDeadline(time.Now().Add(1 * time.Second))
			if bc.WaitReady() == nil {
				t.Errorf("client v%d should not talk to a v%d server", other, v)
			}
			bc.Close()
			break
		}
	}
}

func TestAllVersionsUDP(t *testing.T) {
	for v := 1; v <= 5; v++ {
		srv := startServerV(t, "0123456789abcdef", v, nil)
		cfg := &Config{Host: "127.0.0.1", Port: srv.port(), PSK: "0123456789abcdef", Version: v}
		if v < 3 {
			if cfg.UDPSupported() {
				t.Errorf("v%d must not claim UDP", v)
			}
			if _, err := cfg.DialUDP(context.Background(), nil); err == nil {
				t.Errorf("v%d: UDP should be refused", v)
			}
			continue
		}
		u, err := cfg.DialUDP(context.Background(), nil)
		if err != nil {
			t.Fatalf("v%d: %v", v, err)
		}
		ap := netip.MustParseAddrPort("8.8.4.4:53")
		for i := 0; i < 3; i++ {
			u.WriteTo([]byte("pkt-"+strconv.Itoa(i)), ap)
			u.SetReadDeadline(time.Now().Add(3 * time.Second))
			p, src, err := u.ReadFrom()
			if err != nil || src != ap || string(p) != "pkt-"+strconv.Itoa(i) {
				t.Fatalf("v%d udp %d: %q %v %v", v, i, p, src, err)
			}
		}
		u.Close()
	}
}

func TestShapedPaddingIsNotUniform(t *testing.T) {
	ones := func(b []byte) float64 {
		o := 0
		for _, x := range b {
			for ; x != 0; x &= x - 1 {
				o++
			}
		}
		return float64(o) / float64(8*len(b))
	}
	lo, hi := make([]byte, 40), make([]byte, 40)
	for i := range hi {
		hi[i] = 0xff
	}
	for i := 0; i < 50; i++ {
		if r := ones(shapedPadding(300, lo)); r < 0.55 || r > 0.7 {
			t.Fatalf("after a 0-heavy payload padding has %.3f ones", r)
		}
		if r := ones(shapedPadding(300, hi)); r < 0.2 || r > 0.35 {
			t.Fatalf("after a 1-heavy payload padding has %.3f ones", r)
		}
	}
}

func TestStartFallsBackWhenServerCannotReachProbeTarget(t *testing.T) {
	// The server answers a request only after connecting to its destination; a destination it cannot
	// reach looks like a dead server. Start must then probe the server's own address.
	old := probeTimeout
	probeTimeout = 400 * time.Millisecond
	defer func() { probeTimeout = old }()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	port := ln.Addr().(*net.TCPAddr).Port
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go ServeVersion(c, "0123456789abcdef", 5, func(hp string) string {
				if hp == "1.1.1.1:443" {
					time.Sleep(3 * time.Second) // "unreachable": no answer
				}
				return ln.Addr().String()
			})
		}
	}()
	c := NewClient(Config{Host: "127.0.0.1", Port: port, PSK: "0123456789abcdef", Version: 5}, "off", t.Logf)
	if err := c.Start(); err != nil {
		t.Fatalf("a server that cannot reach the probe target must still count as working: %v", err)
	}
	c.Stop()

	// a wrong PSK must still fail
	bad := NewClient(Config{Host: "127.0.0.1", Port: port, PSK: "wrongwrongwrong1", Version: 5}, "off", t.Logf)
	if err := bad.Start(); err == nil {
		t.Fatal("wrong PSK must fail")
	}
}

func TestStartContinuesWhenServerAnswersNoProbeTarget(t *testing.T) {
	// accepted but silent for every probe target (the server's network reaches none of them):
	// the secret is right, so the connection must come up, without a latency measurement
	old := probeTimeout
	probeTimeout = 400 * time.Millisecond
	defer func() { probeTimeout = old }()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go ServeVersion(c, "0123456789abcdef", 5, func(string) string {
				time.Sleep(3 * time.Second)
				return ln.Addr().String()
			})
		}
	}()
	c := NewClient(Config{Host: "127.0.0.1", Port: ln.Addr().(*net.TCPAddr).Port, PSK: "0123456789abcdef", Version: 5}, "off", t.Logf)
	if err := c.Start(); err != nil {
		t.Fatalf("a silent-but-accepting server must still count as working: %v", err)
	}
	c.Stop()
}

func TestPingIsTheRoundTripToTheServerNotTheTargetConnectTime(t *testing.T) {
	// the server needs 1.5 s to reach its target; the displayed ping must stay a network round trip
	old := probeTimeout
	probeTimeout = 3 * time.Second
	defer func() { probeTimeout = old }()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go ServeVersion(c, "0123456789abcdef", 5, func(string) string {
				time.Sleep(1500 * time.Millisecond)
				return ln.Addr().String()
			})
		}
	}()
	c := NewClient(Config{Host: "127.0.0.1", Port: ln.Addr().(*net.TCPAddr).Port, PSK: "0123456789abcdef", Version: 5}, "off", t.Logf)
	if err := c.Start(); err != nil {
		t.Fatal(err)
	}
	defer c.Stop()
	if ms := c.PingMs(); ms < 0 || ms > 200 {
		t.Fatalf("ping %d ms: must be the TCP round trip to the server, not the %d ms the server needs for its target", ms, 1500)
	}
}
