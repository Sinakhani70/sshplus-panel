package awg

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/tun/netstack"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	wgnet "golang.zx2c4.com/wireguard/tun/netstack"
)

func hexKey(t *testing.T, b64 string) string {
	b, err := base64.StdEncoding.DecodeString(b64)
	if err != nil {
		t.Fatal(err)
	}
	return hex.EncodeToString(b)
}

// A plain WireGuard .conf (no obfuscation keys) against the genuine WireGuard engine
// (golang.zx2c4.com/wireguard), not the AmneziaWG one: the client must work with any WireGuard server.
func TestPlainWireGuardAgainstWireGuard(t *testing.T) {
	sk, ck := genKey(t), genKey(t)
	spub, cpub := pub(t, sk), pub(t, ck)
	port := freeUDP(t)

	stun, snet, err := wgnet.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.66.0.1")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	sdev := device.NewDevice(stun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	defer sdev.Close()
	if err := sdev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.66.0.2/32\n", hexKey(t, sk), port, hexKey(t, cpub))); err != nil {
		t.Fatal(err)
	}
	if err := sdev.Up(); err != nil {
		t.Fatal(err)
	}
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

	ctun, cnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.66.0.2")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	conf, err := Parse("# Home WireGuard\n[Interface]\nPrivateKey = " + ck + "\nAddress = 10.66.0.2/32\nDNS = 1.1.1.1\n[Peer]\nPublicKey = " + spub + "\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = 127.0.0.1:" + fmt.Sprint(port) + "\nPersistentKeepalive = 25\n")
	if err != nil {
		t.Fatal(err)
	}
	if conf.Protocol() != "WireGuard" || conf.Name != "Home WireGuard" {
		t.Fatalf("protocol %q name %q", conf.Protocol(), conf.Name)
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
	c, err := cnet.DialContext(ctx, "tcp", "10.66.0.1:8080")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(15 * time.Second))
	msg := []byte(strings.Repeat("plain-wireguard ", 300))
	c.Write(msg)
	got := make([]byte, len(msg))
	if _, err := io.ReadFull(c, got); err != nil || string(got) != string(msg) {
		t.Fatalf("echo through the tunnel: %v", err)
	}
}

func TestProtocolName(t *testing.T) {
	base := "[Interface]\nPrivateKey = " + genKey(t) + "\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = " + genKey(t) + "\nEndpoint = h:1\n"
	c, err := Parse(base)
	if err != nil || c.Protocol() != "WireGuard" {
		t.Fatalf("%v %q", err, c.Protocol())
	}
	c, _ = Parse(strings.Replace(base, "[Peer]", obf20+"[Peer]", 1))
	if c.Protocol() != "AmneziaWG 2.0" {
		t.Fatal(c.Protocol())
	}
}
