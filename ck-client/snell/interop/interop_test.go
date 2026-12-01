package interop

import (
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"ckclient/snell"
	mh "github.com/metacubex/mihomo/transport/snell"
)

// Everything runs over net.Pipe (no network, no timing luck) with a fixed PSK, against the
// reference client/server of mihomo. v3 is the control: it is the generation known to work in the
// field, so a failure there means the harness is wrong, not the v4 code.
//
// How mihomo treats versions (adapter/outbound/snell.go): "version 5" is mapped to 4 ("Snell v5
// servers are backward-compatible with v4 clients"); the v4 record layer is used for both.

const psk = "0123456789abcdef"

// pipeServer runs mihomo's server side of the protocol on one end of a pipe.
func pipeServer(t *testing.T, end net.Conn, version int, done chan<- struct{}) {
	go func() {
		defer close(done)
		defer end.Close()
		c := mh.ServerStreamConn(end, []byte(psk), version)
		var h [3]byte
		if _, err := io.ReadFull(c, h[:]); err != nil || h[0] != 1 {
			t.Errorf("v%d: bad request header %v %v", version, h, err)
			return
		}
		switch h[1] {
		case mh.CommandConnect, mh.CommandConnectV2:
			if want := version == 2; (h[1] == mh.CommandConnectV2) != want {
				t.Errorf("v%d: client sent command %d", version, h[1])
			}
			var l [1]byte
			io.ReadFull(c, l[:])
			host := make([]byte, l[0])
			io.ReadFull(c, host)
			var p [2]byte
			io.ReadFull(c, p[:])
			if string(host) != "10.9.9.9" || binary.BigEndian.Uint16(p[:]) != 80 {
				t.Errorf("v%d: target %q:%d", version, host, binary.BigEndian.Uint16(p[:]))
			}
			c.Write([]byte{mh.CommandTunnel}) // "tunnel ready"
			io.Copy(c, c)
		case mh.CommandUDP:
			c.Write([]byte{mh.CommandTunnel})
			buf := make([]byte, 65535)
			for {
				n, err := c.Read(buf)
				if err != nil {
					return
				}
				req, err := mh.ParseUDPRequest(buf[:n])
				if err != nil {
					t.Errorf("v%d: UDP request: %v", version, err)
					return
				}
				mh.WritePacketResponse(c, net.UDPAddrFromAddrPort(netip.AddrPortFrom(req.Ip, req.Port)), req.Payload)
			}
		}
	}()
}

// our client against mihomo's server
func TestOurClientAgainstTheReferenceServer(t *testing.T) {
	// {our client version, version of mihomo's server}
	for _, v := range [][2]int{{1, 1}, {2, 2}, {3, 3}, {4, 4}, {5, 5}, {5, 4}} {
		cv, sv := v[0], v[1]
		cfg := &snell.Config{PSK: psk, Version: cv}

		a, b := net.Pipe()
		done := make(chan struct{})
		pipeServer(t, b, sv, done)
		c, err := cfg.ConnectOver(a, "10.9.9.9:80")
		if err != nil {
			t.Fatalf("client v%d vs server v%d: %v", cv, sv, err)
		}
		msg := bytes.Repeat([]byte("reference-"), 20000) // 200 KB: many frames, the ramping payload limit
		go c.Write(msg)
		got := make([]byte, len(msg))
		c.SetReadDeadline(time.Now().Add(15 * time.Second))
		if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, msg) {
			t.Fatalf("client v%d vs server v%d: TCP echo: %v", cv, sv, err)
		}
		c.Close()
		<-done

		if cv < 3 {
			continue
		}
		a, b = net.Pipe()
		done = make(chan struct{})
		pipeServer(t, b, sv, done)
		u, err := cfg.UDPOver(a)
		if err != nil {
			t.Fatalf("client v%d vs server v%d: UDP session: %v", cv, sv, err)
		}
		for _, d := range []string{"8.8.8.8:53", "[2001:4860:4860::8888]:443"} {
			ap := netip.MustParseAddrPort(d)
			if err := u.WriteTo([]byte("dgram "+d), ap); err != nil {
				t.Fatal(err)
			}
			u.SetReadDeadline(time.Now().Add(3 * time.Second))
			p, src, err := u.ReadFrom()
			if err != nil || src != ap || string(p) != "dgram "+d {
				t.Fatalf("client v%d vs server v%d: UDP %s: %q %v %v", cv, sv, d, p, src, err)
			}
		}
		u.Close()
		<-done
	}
}

// mihomo's client against our server
func TestReferenceClientAgainstOurServer(t *testing.T) {
	echo, _ := net.Listen("tcp", "127.0.0.1:0") // the "internet" our server connects to
	defer echo.Close()
	go func() {
		for {
			c, err := echo.Accept()
			if err != nil {
				return
			}
			go func() { io.Copy(c, c); c.Close() }()
		}
	}()
	remap := func(string) string { return echo.Addr().String() }

	for _, v := range []int{1, 2, 3, 4, 5} {
		a, b := net.Pipe()
		go snell.ServeVersion(b, psk, v, remap)
		c := mh.StreamConn(a, []byte(psk), v)
		if err := mh.WriteHeader(c, "10.9.9.9", 80, v, false, nil); err != nil {
			t.Fatalf("v%d: %v", v, err)
		}
		msg := bytes.Repeat([]byte("from-reference-"), 15000)
		go c.Write(msg)
		got := make([]byte, len(msg))
		a.SetReadDeadline(time.Now().Add(15 * time.Second))
		if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, msg) {
			t.Fatalf("reference client v%d vs our server: %v", v, err)
		}
		a.Close()

		if v < 3 {
			continue
		}
		a, b = net.Pipe()
		go snell.ServeVersion(b, psk, v, remap)
		uc := mh.StreamConn(a, []byte(psk), v)
		if err := mh.WriteUDPHeader(uc, v, nil); err != nil {
			t.Fatal(err)
		}
		if err := uc.ReadReply(); err != nil {
			t.Fatalf("v%d: UDP reply: %v", v, err)
		}
		pc := mh.PacketConn(uc)
		dst := &net.UDPAddr{IP: net.ParseIP("8.8.4.4"), Port: 53}
		if _, err := pc.WriteTo([]byte("hi"), dst); err != nil {
			t.Fatal(err)
		}
		a.SetReadDeadline(time.Now().Add(3 * time.Second))
		buf := make([]byte, 100)
		n, from, err := pc.ReadFrom(buf)
		if err != nil || string(buf[:n]) != "hi" || from.String() != "8.8.4.4:53" {
			t.Fatalf("reference client v%d vs our server: UDP %q %v %v", v, buf[:n], from, err)
		}
		a.Close()
	}
}
