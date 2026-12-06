package ckcore

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"strconv"
	"testing"
	"time"

	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	hyl "github.com/metacubex/mihomo/listener/sing_hysteria2"
)

type hyEcho struct{}

func (hyEcho) HandleTCPConn(c net.Conn, _ *C.Metadata)  { io.Copy(c, c); c.Close() }
func (hyEcho) HandleUDPPacket(C.UDPPacket, *C.Metadata) {}
func (hyEcho) NatTable() C.NatTable                     { return nil }

type hyListen struct{}

func (hyListen) Listen(ctx context.Context, n, a string) (net.Listener, error) {
	return (&net.ListenConfig{}).Listen(ctx, n, a)
}
func (hyListen) ListenPacket(ctx context.Context, n, a string) (net.PacketConn, error) {
	return (&net.ListenConfig{}).ListenPacket(ctx, n, a)
}

func hy2Server(t *testing.T, password string) (port int, stop func()) {
	t.Helper()
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "hy2.test"}, DNSNames: []string{"hy2.test"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, _ := x509.CreateCertificate(rand.Reader, tpl, tpl, &k.PublicKey, k)
	kb, _ := x509.MarshalECPrivateKey(k)
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := pc.LocalAddr().String()
	pc.Close()
	srv, err := hyl.New(LC.Hysteria2Server{Enable: true, Listen: addr, Users: map[string]string{"u": password},
		Certificate: string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})),
		PrivateKey:  string(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kb}))}, hyListen{}, hyEcho{})
	if err != nil {
		t.Fatal(err)
	}
	_, ps, _ := net.SplitHostPort(addr)
	port, _ = strconv.Atoi(ps)
	return port, func() { srv.Close() }
}

func TestImportHy2Links(t *testing.T) {
	js, err := ImportText("hysteria2://pw@203.0.113.7:443/?sni=a.example&obfs=salamander&obfs-password=x#one\nhy2://pw@203.0.113.8:8443/#two")
	if err != nil {
		t.Fatal(err)
	}
	var ps []map[string]any
	json.Unmarshal([]byte(js), &ps)
	if len(ps) != 2 || ps[0]["type"] != "hy2" || ps[0]["name"] != "one" || ps[0]["host"] != "203.0.113.7" || ps[1]["port"].(float64) != 8443 || ps[0]["link"] == "" {
		t.Fatalf("%v", ps)
	}
}

func TestEngineHy2(t *testing.T) {
	port, stop := hy2Server(t, "pw-engine-1")
	defer stop()
	link := "hysteria2://pw-engine-1@127.0.0.1:" + strconv.Itoa(port) + "/?insecure=1&sni=hy2.test#t"
	pj, _ := json.Marshal(profile{Name: "t", Type: "hy2", Host: "127.0.0.1", Port: port, Link: link})
	eng, err := NewEngine(string(pj), &packetCount{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := eng.Start(); err != nil {
		t.Fatalf("start: %v\n%s", err, eng.Logs())
	}
	defer eng.Stop()
	c, err := eng.Dial("example.com:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(10 * time.Second))
	c.Write([]byte("through hysteria2"))
	buf := make([]byte, 17)
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "through hysteria2" {
		t.Fatalf("%q %v", buf, err)
	}
	var st map[string]any
	json.Unmarshal([]byte(eng.StatusJSON()), &st)
	if st["link"] != true || st["up"].(float64) == 0 || st["down"].(float64) == 0 {
		t.Fatalf("status %v", st)
	}
}

func TestEngineHy2WrongPassword(t *testing.T) {
	port, stop := hy2Server(t, "right-password")
	defer stop()
	link := "hysteria2://wrong@127.0.0.1:" + strconv.Itoa(port) + "/?insecure=1&sni=hy2.test#t"
	pj, _ := json.Marshal(profile{Name: "t", Type: "hy2", Host: "127.0.0.1", Port: port, Link: link})
	eng, err := NewEngine(string(pj), &packetCount{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := eng.Start(); err == nil {
		eng.Stop()
		t.Fatal("a wrong password must fail at start")
	} else {
		t.Log(err)
	}
}
