package ckcore

import (
	"encoding/json"
	"io"
	"net"
	"strconv"
	"testing"
	"time"
)

// A SOCKS5 client (what mihomo's `type: socks5` node is) talks to SocksProxy, which tunnels to an
// SSH server; a TCP echo and the fake UDPGW stand in for the internet.
func TestSocksProxyTCP(t *testing.T) {
	echo := echoTCP(t)
	gw := fakeUDPGW(t)
	sshAddr := startSSHServer(t, remap{"10.9.9.9:80": echo, "127.0.0.1:7300": gw})
	host, portS, _ := net.SplitHostPort(sshAddr)
	port, _ := strconv.Atoi(portS)
	pj, _ := json.Marshal(profile{Name: "t", Host: host, Port: port, User: "u", Password: "p", UdpgwEnabled: true})
	sp, err := StartSocks(string(pj), "127.0.0.1:0", t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	defer sp.Close()

	c, err := net.DialTimeout("tcp", sp.Addr(), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(15 * time.Second))
	c.Write([]byte{5, 1, 0})
	var m [2]byte
	io.ReadFull(c, m[:])
	// CONNECT 10.9.9.9:80
	c.Write([]byte{5, 1, 0, 1, 10, 9, 9, 9, 0, 80})
	var rep [10]byte
	if _, err := io.ReadFull(c, rep[:]); err != nil || rep[1] != 0 {
		t.Fatalf("connect reply %v %v", rep, err)
	}
	c.Write([]byte("hello through ssh"))
	got := make([]byte, 17)
	if _, err := io.ReadFull(c, got); err != nil || string(got) != "hello through ssh" {
		t.Fatalf("echo %q %v", got, err)
	}
	if up, down, _, link := sp.Stats(); !link || up == 0 || down == 0 {
		t.Fatalf("stats %d %d %v", up, down, link)
	}
}
