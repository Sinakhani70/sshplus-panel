package awg

import (
	"encoding/base64"
	"net"
	"testing"

	"github.com/amnezia-vpn/amneziawg-go/conn"
	"github.com/amnezia-vpn/amneziawg-go/device"
	"github.com/amnezia-vpn/amneziawg-go/tun"
	"golang.org/x/crypto/curve25519"
)

func pub(t *testing.T, priv string) string {
	b, err := base64.StdEncoding.DecodeString(priv)
	if err != nil {
		t.Fatal(err)
	}
	p, err := curve25519.X25519(b, curve25519.Basepoint)
	if err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(p)
}

func freeUDP(t *testing.T) int {
	c, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).Port
}

// startRaw is the server side of the tests: an engine fed with a ready-made UAPI text.
func startRaw(td tun.Device, uapi string) (*device.Device, error) {
	lg := &device.Logger{Verbosef: func(string, ...any) {}, Errorf: func(string, ...any) {}}
	dev := device.NewDevice(td, conn.NewDefaultBind(), lg)
	if err := dev.IpcSet(uapi); err != nil {
		dev.Close()
		return nil, err
	}
	return dev, dev.Up()
}
