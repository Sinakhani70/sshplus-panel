package awg

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun/netstack"
)

func genKey(t *testing.T) string {
	b := make([]byte, 32)
	rand.Read(b)
	b[0] &= 248
	b[31] = (b[31] & 127) | 64
	return base64.StdEncoding.EncodeToString(b)
}

const obf20 = "Jc = 4\nJmin = 50\nJmax = 120\nS1 = 40\nS2 = 90\nS3 = 20\nS4 = 12\nH1 = 100000-200000\nH2 = 300000-400000\nH3 = 500000-600000\nH4 = 700000-800000\n"

func obf31(key string) string {
	return "Jc = 4\nJmin = 50\nJmax = 120\nS1 = 40\nS2 = 90\nS3 = 20\nS4 = 12\nH1 = 1\nH2 = 2\nH3 = 3\nH4 = 4\nHeaderProtectionKey = " + key + "\nContentPaddingAddition = 32-128\n"
}

func TestParseAndVersion(t *testing.T) {
	k := genKey(t)
	cases := map[string]string{
		"1.x": "Jc = 4\nJmin = 50\nJmax = 120\nS1 = 40\nS2 = 90\nH1 = 11\nH2 = 22\nH3 = 33\nH4 = 44\n",
		"2.0": obf20,
		"3.1": obf31(k),
	}
	for want, obf := range cases {
		text := "# my server\n[Interface]\nPrivateKey = " + k + "\nAddress = 10.77.0.2/32\nDNS = 1.1.1.1, 8.8.8.8\nMTU = 1280\n" + obf +
			"\n[Peer]\nPublicKey = " + k + "\nAllowedIPs = 0.0.0.0/0\nEndpoint = vpn.example.com:51999\nPersistentKeepalive = 25\n"
		c, err := Parse(text)
		if err != nil {
			t.Fatalf("%s: %v", want, err)
		}
		if c.Version() != want || c.Name != "my server" || c.Host() != "vpn.example.com" || c.Keepalive != 25 || len(c.DNS) != 2 {
			t.Fatalf("%s: %+v version %s", want, c, c.Version())
		}
		u, err := c.UAPI(netip.MustParseAddr("203.0.113.5"))
		if err != nil || !strings.Contains(u, "endpoint=203.0.113.5:51999\n") || !strings.Contains(u, "allowed_ip=0.0.0.0/0\n") {
			t.Fatalf("%s: uapi %q %v", want, u, err)
		}
		if want == "3.1" && !strings.Contains(u, "header_protection_key=") || strings.Contains(u, "HeaderProtectionKey") {
			t.Fatalf("header key not converted to the engine form: %s", u)
		}
	}
	if !LooksLikeConf("[Interface]\nPrivateKey=x\n[Peer]\n") || LooksLikeConf("ssh://u@h") {
		t.Fatal("LooksLikeConf")
	}
	for _, bad := range []string{"", "[Interface]\nPrivateKey = nope\n", "[Interface]\nFoo = 1\n"} {
		if _, err := Parse(bad); err == nil {
			t.Errorf("%q must fail", bad)
		}
	}
}

// Two real engines over loopback UDP: a client built from our parsed .conf talks to a server built
// the way the panel's awg0 is (same obfuscation keys), TCP goes through the tunnel.
func TestHandshakeAndTraffic(t *testing.T) {
	hk := genKey(t)
	for name, obf := range map[string]string{"1.x": "Jc = 3\nJmin = 40\nJmax = 90\nS1 = 30\nS2 = 60\nH1 = 11\nH2 = 22\nH3 = 33\nH4 = 44\n", "2.0": obf20, "3.1": obf31(hk)} {
		t.Run(name, func(t *testing.T) {
			sk, ck := genKey(t), genKey(t)
			spub, cpub := pub(t, sk), pub(t, ck)
			port := freeUDP(t)

			// server: listens on port, one peer (the client), address 10.77.0.1
			stun, snet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.77.0.1")}, nil, 1280)
			if err != nil {
				t.Fatal(err)
			}
			server, err := Parse("[Interface]\nPrivateKey = " + sk + "\nAddress = 10.77.0.1/24\n" + obf + "[Peer]\nPublicKey = " + cpub + "\nAllowedIPs = 10.77.0.2/32\nEndpoint = 127.0.0.1:1\n")
			if err != nil {
				t.Fatal(err)
			}
			su, _ := server.UAPI(netip.MustParseAddr("127.0.0.1"))
			su = strings.Replace(su, "endpoint=127.0.0.1:1\n", "", 1) + "" // the server learns the client's endpoint
			su = "listen_port=" + fmt.Sprint(port) + "\n" + su
			sdev, err := startRaw(stun, su)
			if err != nil {
				t.Fatal(err)
			}
			defer sdev.Close()
			ln, err := snet.ListenTCP(&net.TCPAddr{Port: 8080})
			if err != nil {
				t.Fatal(err)
			}
			go func() {
				for {
					c, err := ln.Accept()
					if err != nil {
						return
					}
					go func() { io.Copy(c, c); c.Close() }()
				}
			}()

			// client: from a .conf, as the app does it
			ctun, cnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.77.0.2")}, nil, 1280)
			if err != nil {
				t.Fatal(err)
			}
			conf, err := Parse("[Interface]\nPrivateKey = " + ck + "\nAddress = 10.77.0.2/32\n" + obf + "[Peer]\nPublicKey = " + spub + "\nAllowedIPs = 10.77.0.0/24\nEndpoint = 127.0.0.1:" + fmt.Sprint(port) + "\nPersistentKeepalive = 5\n")
			if err != nil {
				t.Fatal(err)
			}
			if conf.Version() != name {
				t.Fatalf("version %s want %s", conf.Version(), name)
			}
			sess, err := Start(conf, ctun, netip.MustParseAddr("127.0.0.1"), t.Logf)
			if err != nil {
				t.Fatal(err)
			}
			defer sess.Stop()
			if err := sess.WaitHandshake(15 * time.Second); err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
			defer cancel()
			c, err := cnet.DialContext(ctx, "tcp", "10.77.0.1:8080")
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			c.SetDeadline(time.Now().Add(15 * time.Second))
			msg := []byte(strings.Repeat("amnezia-"+name+" ", 200))
			c.Write(msg)
			got := make([]byte, len(msg))
			if _, err := io.ReadFull(c, got); err != nil || string(got) != string(msg) {
				t.Fatalf("echo through the tunnel: %v", err)
			}
			if rx, tx, hs, _ := sess.Stats(); rx == 0 || tx == 0 || hs.IsZero() {
				t.Fatalf("stats rx=%d tx=%d hs=%v", rx, tx, hs)
			}
		})
	}
}
