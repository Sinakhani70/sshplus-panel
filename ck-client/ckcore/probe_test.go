package ckcore

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun/netstack"
	"golang.org/x/crypto/curve25519"

	"ckclient/awg"
)

func wgKey() string {
	b := make([]byte, 32)
	rand.Read(b)
	b[0] &= 248
	b[31] = (b[31] & 127) | 64
	return base64.StdEncoding.EncodeToString(b)
}

func wgPub(k string) string {
	b, _ := base64.StdEncoding.DecodeString(k)
	p, _ := curve25519.X25519(b, curve25519.Basepoint)
	return base64.StdEncoding.EncodeToString(p)
}

func probeJSON(t *testing.T, ps []profile) []ProbeResult {
	t.Helper()
	in, _ := json.Marshal(ps)
	out, err := ProbeAll(string(in))
	if err != nil {
		t.Fatal(err)
	}
	var rs []ProbeResult
	if err := json.Unmarshal([]byte(out), &rs); err != nil {
		t.Fatal(err)
	}
	if len(rs) != len(ps) {
		t.Fatalf("%d results for %d profiles: %s", len(rs), len(ps), out)
	}
	return rs
}

func TestProbeTCPAndClosedPort(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			c.Close()
		}
	}()
	open := ln.Addr().(*net.TCPAddr).Port
	l2, _ := net.Listen("tcp", "127.0.0.1:0")
	closed := l2.Addr().(*net.TCPAddr).Port
	l2.Close()
	rs := probeJSON(t, []profile{
		{Name: "ssh", Host: "127.0.0.1", Port: open, User: "u"},
		{Name: "snell", Type: "snell", Host: "127.0.0.1", Port: open, PSK: "x", SnellVersion: 4, Obfs: "http"},
		{Name: "vless", Type: "vless", Host: "127.0.0.1", Port: open, Link: "vless://6fd1a2b3-1111-2222-3333-444455556666@127.0.0.1:" + strconv.Itoa(open) + "?security=tls#v"},
		{Name: "dead", Host: "127.0.0.1", Port: closed, User: "u"},
	})
	for i, want := range []string{"SSH", "Snell v4 http", "VLESS tls", "SSH"} {
		if rs[i].Proto != want {
			t.Errorf("%d proto %q want %q", i, rs[i].Proto, want)
		}
	}
	if !rs[0].OK || !rs[1].OK || !rs[2].OK || rs[0].How != "tcp" || rs[0].Ms < 1 {
		t.Fatalf("%+v", rs)
	}
	if rs[3].OK || rs[3].Err == "" {
		t.Fatalf("a closed port must fail: %+v", rs[3])
	}
}

func TestProbeHy2(t *testing.T) {
	port, stop := hy2Server(t, "pw-probe")
	defer stop()
	good := "hysteria2://pw-probe@127.0.0.1:" + strconv.Itoa(port) + "/?insecure=1&sni=hy2.test#g"
	bad := "hysteria2://nope@127.0.0.1:" + strconv.Itoa(port) + "/?insecure=1&sni=hy2.test#b"
	rs := probeJSON(t, []profile{
		{Name: "good", Type: "hy2", Host: "127.0.0.1", Port: port, Link: good},
		{Name: "bad", Type: "hy2", Host: "127.0.0.1", Port: port, Link: bad},
	})
	if !rs[0].OK || rs[0].How != "session" || rs[0].Proto != "Hysteria2" {
		t.Fatalf("%+v", rs[0])
	}
	if rs[1].OK || !strings.Contains(rs[1].Err, "auth") {
		t.Fatalf("a wrong password must fail with a reason: %+v", rs[1])
	}
}

func TestProbeWireGuard(t *testing.T) {
	sk, ck := wgKey(), wgKey()
	// server: an AmneziaWG-engine peer on loopback (plain WireGuard parameters)
	port := func() int {
		c, _ := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		defer c.Close()
		return c.LocalAddr().(*net.UDPAddr).Port
	}()
	stun, _, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.66.0.1")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	srvConf, err := awg.Parse("[Interface]\nPrivateKey = " + sk + "\nAddress = 10.66.0.1/24\n[Peer]\nPublicKey = " + wgPub(ck) + "\nAllowedIPs = 10.66.0.2/32\nEndpoint = 127.0.0.1:1\n")
	if err != nil {
		t.Fatal(err)
	}
	su, _ := srvConf.UAPI(netip.MustParseAddr("127.0.0.1"))
	su = "listen_port=" + strconv.Itoa(port) + "\n" + strings.Replace(su, "endpoint=127.0.0.1:1\n", "", 1)
	srv, err := startServerForProbe(stun, su)
	if err != nil {
		t.Fatal(err)
	}
	defer srv()

	mk := func(name, key string, p int) profile {
		conf := "[Interface]\nPrivateKey = " + key + "\nAddress = 10.66.0.2/32\n[Peer]\nPublicKey = " + wgPub(sk) + "\nAllowedIPs = 0.0.0.0/0\nEndpoint = 127.0.0.1:" + strconv.Itoa(p) + "\n"
		return profile{Name: name, Type: "awg", Host: "127.0.0.1", Port: p, Conf: conf}
	}
	deadPort := func() int {
		c, _ := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		defer c.Close()
		return c.LocalAddr().(*net.UDPAddr).Port
	}()
	start := time.Now()
	rs := probeJSON(t, []profile{mk("ok", ck, port), mk("wrongkey", wgKey(), port), mk("closed", ck, deadPort)})
	t.Log(time.Since(start))
	if !rs[0].OK || rs[0].How != "handshake" || rs[0].Proto != "WireGuard" {
		t.Fatalf("%+v", rs[0])
	}
	if rs[1].OK || rs[2].OK || rs[1].Err == "" {
		t.Fatalf("wrong key / closed port must fail: %+v %+v", rs[1], rs[2])
	}
}
