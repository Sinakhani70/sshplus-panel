package snell

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/netip"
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
			go Serve(c, psk, func(hp string) string {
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
