package vless

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"strings"
	"testing"
	"time"

	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	hyl "github.com/metacubex/mihomo/listener/sing_hysteria2"
)

func TestParseHy2Link(t *testing.T) {
	l, err := ParseHy2Link("hysteria2://s3cret@example.com:8443/?sni=cdn.example.com&insecure=1&obfs=salamander&obfs-password=ob%20pw&pinSHA256=AA:BB&mport=20000-30000#My%20Node")
	if err != nil {
		t.Fatal(err)
	}
	m := l.Map
	if l.Name != "My Node" || l.Server != "example.com" || l.Port != 8443 || m["password"] != "s3cret" || m["sni"] != "cdn.example.com" ||
		m["skip-cert-verify"] != true || m["obfs"] != "salamander" || m["obfs-password"] != "ob pw" || m["fingerprint"] != "AA:BB" || m["ports"] != "20000-30000" {
		t.Fatalf("%+v", m)
	}
	if Hy2Tag(l) != "Hysteria2 salamander" {
		t.Fatal(Hy2Tag(l))
	}
	// short scheme, user:password, default port, multi-port in the authority, IPv6
	l, err = ParseHy2Link("hy2://user:pw@host.example/#n")
	if err != nil || l.Port != 443 || l.Map["password"] != "user:pw" {
		t.Fatalf("%v %+v", err, l)
	}
	l, err = ParseHy2Link("hysteria2://pw@host.example:1234,5000-6000/?sni=x")
	if err != nil || l.Port != 1234 || l.Map["ports"] != "1234,5000-6000" {
		t.Fatalf("%v %+v", err, l)
	}
	if l, err = ParseHy2Link("hysteria2://pw@[2001:db8::1]:443/"); err != nil || l.Server != "2001:db8::1" {
		t.Fatalf("%v %+v", err, l)
	}
	for _, bad := range []string{"vless://x@h:1", "hysteria2://pw@:443/", "hysteria2://pw@h:99999/", "hysteria2://pw@h:443/?obfs=foo&obfs-password=x", "hysteria2://pw@h:443/?obfs=salamander"} {
		if _, err := ParseHy2Link(bad); err == nil {
			t.Errorf("%q should be refused", bad)
		}
	}
	if !IsHy2Link(" HY2://a@b") || IsHy2Link("ssh://a@b") {
		t.Fatal("IsHy2Link")
	}
	// the Clash node builds a mihomo outbound
	l, _ = ParseHy2Link("hysteria2://pw@127.0.0.1:4433/?insecure=1")
	if c, err := NewHysteria2(l.Map, ""); err != nil {
		t.Fatal(err)
	} else {
		c.Close()
	}
}

type echoTunnel struct{}

func (echoTunnel) HandleTCPConn(c net.Conn, _ *C.Metadata)  { io.Copy(c, c); c.Close() }
func (echoTunnel) HandleUDPPacket(C.UDPPacket, *C.Metadata) {}
func (echoTunnel) NatTable() C.NatTable                     { return nil }

type lcfg struct{}

func (lcfg) Listen(ctx context.Context, n, a string) (net.Listener, error) {
	return (&net.ListenConfig{}).Listen(ctx, n, a)
}
func (lcfg) ListenPacket(ctx context.Context, n, a string) (net.PacketConn, error) {
	return (&net.ListenConfig{}).ListenPacket(ctx, n, a)
}

func hy2SelfSigned(t *testing.T, dir string) (cert, key string) {
	t.Helper()
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "hy2.test"}, DNSNames: []string{"hy2.test"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &k.PublicKey, k)
	if err != nil {
		t.Fatal(err)
	}
	kb, _ := x509.MarshalECPrivateKey(k)
	// mihomo takes the PEM text itself (paths must be inside its own folder)
	return string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})), string(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kb}))
}

// The client against mihomo's own Hysteria 2 server (sing-quic), a different code path than the outbound.
func TestHysteria2Interop(t *testing.T) {
	cert, key := hy2SelfSigned(t, t.TempDir())
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := pc.LocalAddr().String()
	pc.Close()
	_, port, _ := net.SplitHostPort(addr)

	run := func(obfs string) {
		cfg := LC.Hysteria2Server{Enable: true, Listen: addr, Users: map[string]string{"u1": "pw-1234"}, Certificate: cert, PrivateKey: key}
		link := "hysteria2://pw-1234@127.0.0.1:" + port + "/?insecure=1&sni=hy2.test"
		if obfs != "" {
			cfg.Obfs, cfg.ObfsPassword = "salamander", obfs
			link += "&obfs=salamander&obfs-password=" + obfs
		}
		srv, err := hyl.New(cfg, lcfg{}, echoTunnel{})
		if err != nil {
			t.Fatal(err)
		}
		defer srv.Close()
		l, err := ParseHy2Link(link)
		if err != nil {
			t.Fatal(err)
		}
		c, err := NewHysteria2(l.Map, "")
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		conn, err := c.DialTCP(ctx, "203.0.113.5:80")
		if err != nil {
			t.Fatalf("obfs=%q: %v", obfs, err)
		}
		defer conn.Close()
		conn.SetDeadline(time.Now().Add(10 * time.Second))
		if _, err := conn.Write([]byte("hello hysteria")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 14)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "hello hysteria" {
			t.Fatalf("obfs=%q: echo %q, %v", obfs, buf, err)
		}
	}
	run("")
	run("salamander-pw")
	// a wrong password is refused
	srv, err := hyl.New(LC.Hysteria2Server{Enable: true, Listen: addr, Users: map[string]string{"u1": "pw-1234"}, Certificate: cert, PrivateKey: key}, lcfg{}, echoTunnel{})
	if err != nil {
		t.Fatal(err)
	}
	l, _ := ParseHy2Link("hysteria2://wrong@127.0.0.1:" + port + "/?insecure=1&sni=hy2.test")
	c, _ := NewHysteria2(l.Map, "")
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	if conn, err := c.DialTCP(ctx, "203.0.113.5:80"); err == nil {
		conn.Close()
		t.Fatal("wrong password was accepted")
	}
	cancel()
	c.Close()
	srv.Close()
}

// The panel's own links carry insecure=1 together with pinSHA256 (self-signed certificate, pinned):
// the right pin connects, a wrong pin is refused.
func TestHysteria2Pin(t *testing.T) {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tpl := &x509.Certificate{SerialNumber: big.NewInt(7), Subject: pkix.Name{CommonName: "www.bing.com"}, DNSNames: []string{"www.bing.com"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, _ := x509.CreateCertificate(rand.Reader, tpl, tpl, &k.PublicKey, k)
	kb, _ := x509.MarshalECPrivateKey(k)
	sum := sha256.Sum256(der)
	pin := strings.ToUpper(hex.EncodeToString(sum[:]))
	colon := ""
	for i := 0; i < len(pin); i += 2 {
		if i > 0 {
			colon += ":"
		}
		colon += pin[i : i+2]
	}
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	addr := pc.LocalAddr().String()
	pc.Close()
	_, port, _ := net.SplitHostPort(addr)
	srv, err := hyl.New(LC.Hysteria2Server{Enable: true, Listen: addr, Users: map[string]string{"ali": "pw-ali"},
		Certificate: string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})),
		PrivateKey:  string(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kb}))}, lcfg{}, echoTunnel{})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	try := func(pw, pinv string) error {
		l, err := ParseHy2Link("hy2://" + pw + "@127.0.0.1:" + port + "/?sni=www.bing.com&insecure=1&pinSHA256=" + pinv + "#CK-ali")
		if err != nil {
			t.Fatal(err)
		}
		c, err := NewHysteria2(l.Map, "")
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		conn, err := c.DialTCP(ctx, "203.0.113.5:80")
		if err == nil {
			conn.Close()
		}
		return err
	}
	if err := try("pw-ali", colon); err != nil {
		t.Fatalf("right pin: %v", err)
	}
	if err := try("pw-ali", strings.Repeat("00:", 31)+"00"); err == nil {
		t.Fatal("a wrong pin was accepted")
	} else {
		t.Log(err)
	}
}

type slowEcho struct{}

func (slowEcho) HandleTCPConn(c net.Conn, _ *C.Metadata) {
	buf := make([]byte, 1)
	if _, err := io.ReadFull(c, buf); err == nil {
		time.Sleep(120 * time.Millisecond) // the answer comes 120 ms after the request
		c.Write(buf)
	}
	c.Close()
}
func (slowEcho) HandleUDPPacket(C.UDPPacket, *C.Metadata) {}
func (slowEcho) NatTable() C.NatTable                     { return nil }

// The ping must follow the server's real answer time (it showed 1 ms before: the stream is opened lazily).
func TestHysteria2RoundTripIsReal(t *testing.T) {
	cert, key := hy2SelfSigned(t, t.TempDir())
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	addr := pc.LocalAddr().String()
	pc.Close()
	_, port, _ := net.SplitHostPort(addr)
	srv, err := hyl.New(LC.Hysteria2Server{Enable: true, Listen: addr, Users: map[string]string{"u": "pw"}, Certificate: cert, PrivateKey: key}, lcfg{}, slowEcho{})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	l, _ := ParseHy2Link("hysteria2://pw@127.0.0.1:" + port + "/?insecure=1&sni=hy2.test")
	c, err := NewHysteria2(l.Map, "")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	d, err := c.RoundTrip(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if d < 110*time.Millisecond || d > 2*time.Second {
		t.Fatalf("round trip %v, the server answered after 120 ms", d)
	}
}
