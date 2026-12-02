package vless

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/binary"
	utls "github.com/metacubex/utls"
	"io"
	"math/big"
	"net"
	"strings"
	"testing"
	"time"
)

func TestParseLinkReality(t *testing.T) {
	l, err := ParseLink("vless://6fd1a2b3-1111-2222-3333-444455556666@203.0.113.7:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA&sid=ab12&spx=%2F&type=tcp#My%20Reality")
	if err != nil {
		t.Fatal(err)
	}
	m := l.Map
	ro, _ := m["reality-opts"].(map[string]any)
	if l.Name != "My Reality" || m["flow"] != "xtls-rprx-vision" || m["servername"] != "www.microsoft.com" || m["client-fingerprint"] != "chrome" ||
		ro["support-x25519mlkem768"] != true || ro["public-key"] != "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA" || ro["short-id"] != "ab12" || m["network"] != "tcp" || m["tls"] != true {
		t.Fatalf("%+v", m)
	}
	if l.Tag() != "VLESS reality vision" {
		t.Fatalf("tag %q", l.Tag())
	}
	if _, err := New(m, ""); err != nil {
		t.Fatalf("mihomo rejected the node: %v", err)
	}
}

func TestParseLinkTransports(t *testing.T) {
	cases := map[string]string{
		"vless://u@h.example:443?security=tls&type=ws&host=cdn.example&path=%2Fws&sni=cdn.example#a":            "ws",
		"vless://u@h.example:443?security=tls&type=grpc&serviceName=svc&alpn=h2#b":                              "grpc",
		"vless://u@h.example:443?security=tls&type=h2&host=a.example&path=%2Fx#c":                               "h2",
		"vless://u@h.example:443?security=tls&type=xhttp&path=%2Fx&mode=auto#d":                                 "xhttp",
		"vless://u@h.example:80?type=httpupgrade&path=%2Fup#e":                                                  "ws",
		"vless://00000000-0000-0000-0000-000000000000@h.example:8443?security=tls&sni=h.example&type=tcp#plain": "tcp",
	}
	for link, want := range cases {
		l, err := ParseLink(link)
		if err != nil {
			t.Fatalf("%s: %v", link, err)
		}
		if l.Map["network"] != want {
			t.Fatalf("%s: network %v", link, l.Map["network"])
		}
		if _, err := New(withUUID(l.Map), "198.51.100.9"); err != nil {
			t.Fatalf("%s: mihomo: %v", link, err)
		}
	}
	for _, bad := range []string{"ssh://u@h:1", "vless://@h:443", "vless://u@h:0", "vless://u@h:443?type=kcp", "vless://u@h:443?security=reality", "vless://u@h:443?security=xtls"} {
		if _, err := ParseLink(bad); err == nil {
			t.Errorf("%q must fail", bad)
		}
	}
}

// withUUID gives links with a placeholder id a real UUID (mihomo checks the format).
func withUUID(m map[string]any) map[string]any {
	c := copyMap(m)
	c["uuid"] = "6fd1a2b3-1111-2222-3333-444455556666"
	return c
}

func TestDialAddrKeepsSNIAndHostHeader(t *testing.T) {
	l, _ := ParseLink("vless://u@cdn.example:443?security=tls&type=ws&path=%2Fws#a")
	c := withDialAddr(l.Map, "198.51.100.9")
	h := c["ws-opts"].(map[string]any)["headers"].(map[string]any)
	if c["server"] != "198.51.100.9" || c["servername"] != "cdn.example" || h["Host"] != "cdn.example" {
		t.Fatalf("%+v", c)
	}
	if l.Map["server"] != "cdn.example" { // the original is not modified
		t.Fatal("original changed")
	}
}

// ---- a minimal VLESS server (wire format of the protocol) to test the client end to end

func vlessServer(t *testing.T, ln net.Listener, uuid [16]byte, handle func(c net.Conn, network string, addr string)) {
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				c.SetReadDeadline(time.Now().Add(10 * time.Second))
				var h [18]byte // version, uuid, addons length
				if _, err := io.ReadFull(c, h[:]); err != nil || h[0] != 0 || !bytes.Equal(h[1:17], uuid[:]) {
					return
				}
				if n := int(h[17]); n > 0 {
					io.ReadFull(c, make([]byte, n))
				}
				var cmd [1]byte
				io.ReadFull(c, cmd[:])
				var pb [2]byte
				io.ReadFull(c, pb[:])
				var at [1]byte
				io.ReadFull(c, at[:])
				var addr string
				switch at[0] {
				case 1:
					var b [4]byte
					io.ReadFull(c, b[:])
					addr = net.IP(b[:]).String()
				case 2:
					var l [1]byte
					io.ReadFull(c, l[:])
					b := make([]byte, l[0])
					io.ReadFull(c, b)
					addr = string(b)
				case 3:
					var b [16]byte
					io.ReadFull(c, b[:])
					addr = net.IP(b[:]).String()
				}
				c.SetReadDeadline(time.Time{})
				c.Write([]byte{0, 0}) // version, no addons
				handle(c, map[byte]string{1: "tcp", 2: "udp"}[cmd[0]], net.JoinHostPort(addr, fmtInt(int(binary.BigEndian.Uint16(pb[:])))))
			}()
		}
	}()
}

func fmtInt(n int) string {
	if n == 0 {
		return "0"
	}
	var b []byte
	for n > 0 {
		b = append([]byte{byte('0' + n%10)}, b...)
		n /= 10
	}
	return string(b)
}

func selfSigned(t *testing.T, host string) tls.Certificate {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: host}, DNSNames: []string{host},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &k.PublicKey, k)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: k}
}

func TestClientAgainstAVlessServer(t *testing.T) {
	uuid := [16]byte{0x6f, 0xd1, 0xa2, 0xb3, 0x11, 0x11, 0x22, 0x22, 0x33, 0x33, 0x44, 0x44, 0x55, 0x55, 0x66, 0x66}
	for _, useTLS := range []bool{false, true} {
		name := "plain"
		if useTLS {
			name = "tls"
		}
		t.Run(name, func(t *testing.T) {
			ln, err := net.Listen("tcp", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer ln.Close()
			var sl net.Listener = ln
			if useTLS {
				sl = tls.NewListener(ln, &tls.Config{Certificates: []tls.Certificate{selfSigned(t, "vless.test")}})
			}
			var gotNet, gotAddr string
			vlessServer(t, sl, uuid, func(c net.Conn, network, addr string) {
				gotNet, gotAddr = network, addr
				io.Copy(c, c) // echo
			})
			port := ln.Addr().(*net.TCPAddr).Port
			link := "vless://6fd1a2b3-1111-2222-3333-444455556666@127.0.0.1:" + fmtInt(port) + "?encryption=none&type=tcp"
			if useTLS {
				link += "&security=tls&sni=vless.test&allowInsecure=1"
			}
			l, err := ParseLink(link + "#t")
			if err != nil {
				t.Fatal(err)
			}
			c, err := New(l.Map, "")
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			conn, err := c.DialTCP(ctx, "example.com:8080")
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			conn.SetDeadline(time.Now().Add(10 * time.Second))
			conn.Write([]byte("hello vless"))
			buf := make([]byte, 11)
			if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "hello vless" {
				t.Fatalf("echo %q %v", buf, err)
			}
			if gotNet != "tcp" || gotAddr != "example.com:8080" {
				t.Fatalf("server saw %s %s", gotNet, gotAddr)
			}
		})
	}
}

// REALITY: the client built from a share link authenticates against a REALITY server (the library
// Xray's REALITY port is made of) with a camouflage site of our own. Plain VLESS inside; the
// Vision flow is not covered here.
func TestRealityHandshake(t *testing.T) {
	// the camouflage site: a TLS 1.3 server that knows "www.example.com"
	dest, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{selfSigned(t, "www.example.com")}, MinVersion: tls.VersionTLS13, NextProtos: []string{"h2", "http/1.1"}})
	if err != nil {
		t.Fatal(err)
	}
	defer dest.Close()
	go func() {
		for {
			c, err := dest.Accept()
			if err != nil {
				return
			}
			go func() { io.Copy(io.Discard, c); c.Close() }()
		}
	}()

	priv, _ := ecdh.X25519().GenerateKey(rand.Reader)
	pub := base64.RawURLEncoding.EncodeToString(priv.PublicKey().Bytes())
	rc := &utls.RealityConfig{Type: "tcp", Dest: dest.Addr().String(), PrivateKey: priv.Bytes(), ServerNames: map[string]bool{"www.example.com": true},
		ShortIds: map[[8]byte]bool{{0xab, 0x12, 0xcd, 0x34}: true},
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			return net.Dial(network, address)
		}}
	rc.SessionTicketsDisabled = true
	rc.Time = time.Now
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	uuid := [16]byte{0x6f, 0xd1, 0xa2, 0xb3, 0x11, 0x11, 0x22, 0x22, 0x33, 0x33, 0x44, 0x44, 0x55, 0x55, 0x66, 0x66}
	authed := make(chan struct{}, 4)
	vlessServer(t, realityListener{ln, rc, authed}, uuid, func(c net.Conn, network, addr string) { io.Copy(c, c) })

	port := ln.Addr().(*net.TCPAddr).Port
	mk := func(sid, sni string) *Client {
		l, err := ParseLink("vless://6fd1a2b3-1111-2222-3333-444455556666@127.0.0.1:" + fmtInt(port) + "?encryption=none&security=reality&sni=" + sni + "&fp=chrome&pbk=" + pub + "&sid=" + sid + "&type=tcp#r")
		if err != nil {
			t.Fatal(err)
		}
		c, err := New(l.Map, "")
		if err != nil {
			t.Fatal(err)
		}
		return c
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	good := mk("ab12cd34", "www.example.com")
	defer good.Close()
	conn, err := good.DialTCP(ctx, "example.com:80")
	if err != nil {
		t.Fatalf("REALITY with the right settings: %v", err)
	}
	conn.SetDeadline(time.Now().Add(10 * time.Second))
	conn.Write([]byte("hello reality"))
	buf := make([]byte, 13)
	if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "hello reality" {
		t.Fatalf("echo %q %v", buf, err)
	}
	conn.Close()

	// a wrong short id must fail with the REALITY message that Explain turns into advice
	bad := mk("ffff0000", "www.example.com")
	defer bad.Close()
	if c, err := bad.DialTCP(ctx, "example.com:80"); err == nil {
		c.Write([]byte("x"))
		c.SetReadDeadline(time.Now().Add(3 * time.Second))
		_, rerr := c.Read(make([]byte, 1))
		c.Close()
		if rerr == nil {
			t.Fatal("a wrong short id must not work")
		}
	} else if e := Explain(err); !strings.Contains(e, "REALITY") {
		t.Fatalf("unexpected error: %v", err)
	}
}

type realityListener struct {
	net.Listener
	rc     *utls.RealityConfig
	authed chan struct{}
}

func (l realityListener) Accept() (net.Conn, error) {
	for {
		c, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		rc, err := utls.RealityServer(context.Background(), c, l.rc)
		if err != nil { // not a REALITY client: the camouflage site answered it, nothing for us
			c.Close()
			continue
		}
		l.authed <- struct{}{}
		return rc, nil
	}
}
