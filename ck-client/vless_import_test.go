package main

import "testing"

func TestImportVlessLink(t *testing.T) {
	ps, err := ImportFromText("vless://6fd1a2b3-1111-2222-3333-444455556666@203.0.113.7:443?encryption=none&security=tls&sni=a.example&type=ws&path=%2Fws#CDN%20one")
	if err != nil || len(ps) != 1 {
		t.Fatalf("%v %v", ps, err)
	}
	p := ps[0]
	if !p.isVLESS() || p.Name != "CDN one" || p.Host != "203.0.113.7" || p.Port != 443 || p.Mode != "vpn" || p.Link == "" {
		t.Fatalf("%+v", p)
	}
	if _, err := ImportFromText("vless://u@h:443?type=kcp"); err == nil {
		t.Fatal("an unsupported transport must fail with a message")
	}
}
