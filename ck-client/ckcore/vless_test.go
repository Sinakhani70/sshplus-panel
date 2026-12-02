package ckcore

import (
	"encoding/json"
	"io"
	"net"
	"strconv"
	"testing"
	"time"
)

// a minimal VLESS server: reads the request header, answers {0,0}, then echoes
func miniVless(t *testing.T) (port int, stop func()) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				var h [18]byte
				if _, err := io.ReadFull(c, h[:]); err != nil {
					return
				}
				io.ReadFull(c, make([]byte, h[17]))
				var cmd, at [1]byte
				var pb [2]byte
				io.ReadFull(c, cmd[:])
				io.ReadFull(c, pb[:])
				io.ReadFull(c, at[:])
				switch at[0] {
				case 1:
					io.ReadFull(c, make([]byte, 4))
				case 2:
					var l [1]byte
					io.ReadFull(c, l[:])
					io.ReadFull(c, make([]byte, l[0]))
				case 3:
					io.ReadFull(c, make([]byte, 16))
				}
				c.Write([]byte{0, 0})
				io.Copy(c, c)
			}()
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port, func() { ln.Close() }
}

func TestImportVlessLinks(t *testing.T) {
	js, err := ImportText("vless://6fd1a2b3-1111-2222-3333-444455556666@203.0.113.7:443?security=tls&sni=a.example&type=ws&path=%2Fws#one\nvless://6fd1a2b3-1111-2222-3333-444455556666@203.0.113.8:8443?type=tcp#two")
	if err != nil {
		t.Fatal(err)
	}
	var ps []map[string]any
	json.Unmarshal([]byte(js), &ps)
	if len(ps) != 2 || ps[0]["type"] != "vless" || ps[0]["name"] != "one" || ps[0]["host"] != "203.0.113.7" || ps[1]["port"].(float64) != 8443 || ps[0]["link"] == "" {
		t.Fatalf("%v", ps)
	}
}

func TestEngineVless(t *testing.T) {
	port, stop := miniVless(t)
	defer stop()
	link := "vless://6fd1a2b3-1111-2222-3333-444455556666@127.0.0.1:" + strconv.Itoa(port) + "?type=tcp#t"
	pj, _ := json.Marshal(profile{Name: "t", Type: "vless", Host: "127.0.0.1", Port: port, Link: link})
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
	c.Write([]byte("through vless"))
	buf := make([]byte, 13)
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "through vless" {
		t.Fatalf("%q %v", buf, err)
	}
	var st map[string]any
	json.Unmarshal([]byte(eng.StatusJSON()), &st)
	if st["link"] != true || st["up"].(float64) == 0 || st["down"].(float64) == 0 {
		t.Fatalf("status %v", st)
	}
}
