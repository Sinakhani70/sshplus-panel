package main

import (
	"crypto/rand"
	"encoding/base64"
	"strings"
	"testing"
)

func TestImportAWGConfFile(t *testing.T) {
	b := make([]byte, 32)
	rand.Read(b)
	k := base64.StdEncoding.EncodeToString(b)
	conf := "[Interface]\nPrivateKey = " + k + "\nAddress = 10.77.0.2/32\nDNS = 1.1.1.1\nMTU = 1280\nJc = 4\nJmin = 50\nJmax = 120\nS1 = 40\nS2 = 90\nS3 = 20\nS4 = 12\nH1 = 100000-200000\nH2 = 300000-400000\nH3 = 500000-600000\nH4 = 700000-800000\n" +
		"[Peer]\nPublicKey = " + k + "\nAllowedIPs = 0.0.0.0/0\nEndpoint = 203.0.113.9:51999\nPersistentKeepalive = 25\n"
	ps, err := ImportFromText(conf)
	if err != nil || len(ps) != 1 {
		t.Fatalf("%v %v", ps, err)
	}
	p := ps[0]
	if !p.isAWG() || p.Host != "203.0.113.9" || p.Port != 51999 || p.Address != "10.77.0.2/32" || p.Mode != "vpn" || p.Conf != strings.TrimSpace(conf) {
		t.Fatalf("%+v", p)
	}
}
