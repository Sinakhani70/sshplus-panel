package ckcore

import (
	"github.com/amnezia-vpn/amneziawg-go/conn"
	"github.com/amnezia-vpn/amneziawg-go/device"
	"github.com/amnezia-vpn/amneziawg-go/tun"
)

// startServerForProbe is the server side of the WireGuard probe test: an engine fed with a UAPI text.
func startServerForProbe(td tun.Device, uapi string) (func(), error) {
	lg := &device.Logger{Verbosef: func(string, ...any) {}, Errorf: func(string, ...any) {}}
	dev := device.NewDevice(td, conn.NewDefaultBind(), lg)
	if err := dev.IpcSet(uapi); err != nil {
		dev.Close()
		return nil, err
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, err
	}
	return dev.Close, nil
}
