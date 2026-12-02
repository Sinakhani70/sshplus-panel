package awg

import (
	"errors"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/conn"
	"github.com/amnezia-vpn/amneziawg-go/device"
	"github.com/amnezia-vpn/amneziawg-go/tun"
)

// Session is a running AmneziaWG device.
type Session struct {
	dev  *device.Device
	conf *Config
}

// Start brings the device up on td (a wintun adapter, or the engine's packet bridge). endpointIP is
// the server address resolved beforehand.
func Start(c *Config, td tun.Device, endpointIP netip.Addr, logf func(string, ...any)) (*Session, error) {
	uapi, err := c.UAPI(endpointIP)
	if err != nil {
		return nil, err
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	lg := &device.Logger{
		Verbosef: func(f string, a ...any) {},
		Errorf:   func(f string, a ...any) { logf("amneziawg: "+f, a...) },
	}
	dev := device.NewDevice(td, conn.NewDefaultBind(), lg)
	if err := dev.IpcSet(uapi); err != nil {
		dev.Close()
		return nil, fmt.Errorf("the engine rejected the configuration: %w", err)
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, err
	}
	return &Session{dev: dev, conf: c}, nil
}

// Stop closes the device (and with it the tunnel and the UDP socket).
func (s *Session) Stop() { s.dev.Close() }

// Done is closed when the device has stopped.
func (s *Session) Done() <-chan struct{} { return s.dev.Wait() }

// Stats reads the peer counters; handshake is the zero time when none happened yet.
func (s *Session) Stats() (rx, tx int64, handshake time.Time, err error) {
	out, err := s.dev.IpcGet()
	if err != nil {
		return 0, 0, time.Time{}, err
	}
	var sec, nsec int64
	for _, line := range strings.Split(out, "\n") {
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		n, _ := strconv.ParseInt(v, 10, 64)
		switch k {
		case "rx_bytes":
			rx += n
		case "tx_bytes":
			tx += n
		case "last_handshake_time_sec":
			sec = max(sec, n)
		case "last_handshake_time_nsec":
			nsec = n
		}
	}
	if sec > 0 {
		handshake = time.Unix(sec, nsec)
	}
	return rx, tx, handshake, nil
}

// WaitHandshake blocks until the first handshake completed (the server answered with this
// configuration) or the timeout passed.
func (s *Session) WaitHandshake(timeout time.Duration) error {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if _, _, hs, err := s.Stats(); err == nil && !hs.IsZero() {
			return nil
		}
		select {
		case <-s.dev.Wait():
			return errors.New("the device stopped")
		case <-time.After(250 * time.Millisecond):
		}
	}
	return errors.New("no handshake: check the endpoint and port, the firewall and that the obfuscation parameters (S1-S4, H1-H4, I1, HeaderProtectionKey) match the server")
}
