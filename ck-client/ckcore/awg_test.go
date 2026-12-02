package ckcore

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/conn"
	"github.com/amnezia-vpn/amneziawg-go/device"
	"github.com/amnezia-vpn/amneziawg-go/tun/netstack"
	"golang.org/x/crypto/curve25519"
)

func awgKey() string {
	b := make([]byte, 32)
	rand.Read(b)
	b[0] &= 248
	b[31] = (b[31] & 127) | 64
	return base64.StdEncoding.EncodeToString(b)
}

func awgPub(priv string) string {
	b, _ := base64.StdEncoding.DecodeString(priv)
	p, _ := curve25519.X25519(b, curve25519.Basepoint)
	return base64.StdEncoding.EncodeToString(p)
}

type packetCount struct {
	mu sync.Mutex
	n  int
}

func (p *packetCount) WritePacket([]byte) { p.mu.Lock(); p.n++; p.mu.Unlock() }

const awgObf31 = "Jc = 4\nJmin = 50\nJmax = 120\nS1 = 40\nS2 = 90\nS3 = 20\nS4 = 12\nH1 = 1\nH2 = 2\nH3 = 3\nH4 = 4\n"

func TestImportAWGConf(t *testing.T) {
	k := awgKey()
	conf := "# Home server\n[Interface]\nPrivateKey = " + k + "\nAddress = 10.8.1.2/32\nDNS = 9.9.9.9\nMTU = 1280\n" + awgObf31 +
		"[Peer]\nPublicKey = " + awgPub(k) + "\nAllowedIPs = 0.0.0.0/0\nEndpoint = vpn.example.com:51999\n"
	js, err := ImportText(conf)
	if err != nil {
		t.Fatal(err)
	}
	var ps []map[string]any
	json.Unmarshal([]byte(js), &ps)
	if len(ps) != 1 || ps[0]["type"] != "awg" || ps[0]["name"] != "Home server" || ps[0]["host"] != "vpn.example.com" ||
		ps[0]["port"].(float64) != 51999 || ps[0]["address"] != "10.8.1.2/32" || ps[0]["conf"] == "" {
		t.Fatalf("%v", ps)
	}
	if _, err := ImportText("[Interface]\nPrivateKey = bad\n[Peer]\n"); err == nil {
		t.Fatal("a broken conf must fail")
	}
}

// The engine in AmneziaWG mode: Start returns after a real handshake with a (user-space) server.
func TestEngineAWGHandshake(t *testing.T) {
	sk, ck := awgKey(), awgKey()
	udp, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	port := udp.LocalAddr().(*net.UDPAddr).Port
	udp.Close()

	stun, snet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.77.0.1")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	dev := device.NewDevice(stun, conn.NewDefaultBind(), &device.Logger{Verbosef: func(string, ...any) {}, Errorf: func(string, ...any) {}})
	su := fmt.Sprintf("private_key=%x\nlisten_port=%d\n", mustB64(sk), port) +
		strings.NewReplacer("Jc = ", "jc=", "Jmin = ", "jmin=", "Jmax = ", "jmax=", "S1 = ", "s1=", "S2 = ", "s2=", "S3 = ", "s3=", "S4 = ", "s4=",
			"H1 = ", "h1=", "H2 = ", "h2=", "H3 = ", "h3=", "H4 = ", "h4=").Replace(awgObf31) +
		fmt.Sprintf("replace_peers=true\npublic_key=%x\nallowed_ip=10.77.0.2/32\n", mustB64(awgPub(ck)))
	if err := dev.IpcSet(su); err != nil {
		t.Fatal(err)
	}
	dev.Up()
	defer dev.Close()
	for _, p := range []int{8080, 53} { // an echo server and a "DNS" server inside the far end
		ln, err := snet.ListenTCP(&net.TCPAddr{Port: p})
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
	}

	conf := "[Interface]\nPrivateKey = " + ck + "\nAddress = 10.77.0.2/32\nDNS = 10.77.0.1\nMTU = 1280\n" + awgObf31 +
		"[Peer]\nPublicKey = " + awgPub(sk) + "\nAllowedIPs = 0.0.0.0/0\nEndpoint = 127.0.0.1:" + fmt.Sprint(port) + "\nPersistentKeepalive = 5\n"
	pj, _ := json.Marshal(profile{Name: "t", Type: "awg", Host: "127.0.0.1", Port: port, Conf: conf})
	sink := &packetCount{}
	eng, err := NewEngine(string(pj), sink, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := eng.Start(); err != nil {
		t.Fatalf("start: %v\n%s", err, eng.Logs())
	}
	defer eng.Stop()
	var st map[string]any
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		json.Unmarshal([]byte(eng.StatusJSON()), &st)
		if st["link"] == true {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if st["link"] != true {
		t.Fatalf("status %v", st)
	}
	// a packet from the device goes into the tunnel without error (handshake is already done)
	pkt := make([]byte, 28)
	pkt[0], pkt[9] = 0x45, 17
	copy(pkt[12:16], []byte{10, 77, 0, 2})
	copy(pkt[16:20], []byte{10, 77, 0, 1})
	pkt[2], pkt[3] = 0, 28
	eng.InputPacket(pkt)

	// the engine's own stack reaches the far end through the tunnel (dashboard tests, Android)
	c, err := eng.Dial("10.77.0.1:8080")
	if err != nil {
		t.Fatalf("dial through the tunnel: %v\n%s", err, eng.Logs())
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(10 * time.Second))
	c.Write([]byte("through the engine's own stack"))
	got := make([]byte, 30)
	if _, err := io.ReadFull(c, got); err != nil || string(got) != "through the engine's own stack" {
		t.Fatalf("echo: %q %v", got, err)
	}
	// and the ping is measured the same way
	deadline = time.Now().Add(8 * time.Second)
	var ping float64 = -1
	for time.Now().Before(deadline) && ping < 0 {
		json.Unmarshal([]byte(eng.StatusJSON()), &st)
		ping, _ = st["pingMs"].(float64)
		time.Sleep(200 * time.Millisecond)
	}
	if ping < 0 {
		t.Fatalf("no ping measured: %v", st)
	}
}

func mustB64(s string) []byte { b, _ := base64.StdEncoding.DecodeString(s); return b }
