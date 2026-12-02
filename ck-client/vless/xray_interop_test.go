package vless

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"io"
	"net"
	"testing"
	"time"

	xreality "github.com/xtls/reality"
)

// The client built from a share link against the REALITY server library of Xray-core itself
// (github.com/xtls/reality) - the library only, as a test fixture - with a camouflage site of our own.
func TestRealityAgainstXrayServerLibrary(t *testing.T) {
	dest, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{selfSigned(t, "addons.mozilla.org")}, MinVersion: tls.VersionTLS13, NextProtos: []string{"h2", "http/1.1"}})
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
	cfg := &xreality.Config{
		Type: "tcp", Dest: dest.Addr().String(), ServerNames: map[string]bool{"addons.mozilla.org": true},
		PrivateKey: priv, ShortIds: map[[8]byte]bool{{0xb1, 0x50, 0x8e, 0xa0}: true},
		Time: time.Now, SessionTicketsDisabled: true, DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			return net.Dial(network, address)
		},
	}
	xreality.DetectPostHandshakeRecordsLens(cfg) // Xray does this at start-up: the server needs it to finish the handshake
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	uuid := [16]byte{0x6f, 0xd1, 0xa2, 0xb3, 0x11, 0x11, 0x22, 0x22, 0x33, 0x33, 0x44, 0x44, 0x55, 0x55, 0x66, 0x66}
	vlessServer(t, xrayListener{ln, cfg}, uuid, func(c net.Conn, network, addr string) { io.Copy(c, c) })

	link := "vless://6fd1a2b3-1111-2222-3333-444455556666@127.0.0.1:" + fmtInt(ln.Addr().(*net.TCPAddr).Port) +
		"?encryption=none&security=reality&sni=addons.mozilla.org&fp=chrome&pbk=" + pub + "&sid=b1508ea0&type=tcp#x"
	l, err := ParseLink(link)
	if err != nil {
		t.Fatal(err)
	}
	c, err := New(l.Map, "")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	conn, err := c.DialTCP(ctx, "example.com:80")
	if err != nil {
		t.Fatalf("against Xray's REALITY server: %v", err)
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(10 * time.Second))
	conn.Write([]byte("hello xray reality"))
	buf := make([]byte, 18)
	if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "hello xray reality" {
		t.Fatalf("echo %q %v", buf, err)
	}
}

type xrayListener struct {
	net.Listener
	cfg *xreality.Config
}

func (l xrayListener) Accept() (net.Conn, error) {
	for {
		c, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		rc, err := xreality.Server(context.Background(), c, l.cfg)
		if err != nil {
			c.Close()
			continue
		}
		return rc, nil
	}
}
