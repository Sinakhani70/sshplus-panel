package main

import (
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"ckclient/ckcore"
	"gopkg.in/yaml.v3"
)

func TestSubscriptionBecomesClashProfile(t *testing.T) {
	d := &daemon{path: filepath.Join(t.TempDir(), "ckssh.json"), entries: map[string]*entry{}, proxies: map[string]*ckcore.SocksProxy{}}
	text := "ssh://u:p@203.0.113.7:22#CK-ssh-1\nCK-Snell = snell, 203.0.113.7, 20443, psk=Abc123Abc123Abc123, version=5, obfs=tls"
	r := httptest.NewRequest("GET", "/sub?url="+url.QueryEscape(text), nil)
	w := httptest.NewRecorder()
	d.handleSub(w, r)
	if w.Code != 200 {
		t.Fatalf("%d %s", w.Code, w.Body.String())
	}
	defer func() {
		for _, p := range d.proxies {
			p.Close()
		}
	}()
	var doc struct {
		Proxies []map[string]any `yaml:"proxies"`
		Rules   []string         `yaml:"rules"`
	}
	if err := yaml.Unmarshal(w.Body.Bytes(), &doc); err != nil {
		t.Fatal(err)
	}
	var ssh, snell map[string]any
	for _, p := range doc.Proxies {
		switch p["type"] {
		case "socks5":
			ssh = p
		case "snell":
			snell = p
		}
	}
	if ssh == nil || ssh["server"] != "127.0.0.1" || ssh["port"].(int) < firstPort {
		t.Fatalf("ssh node: %v", ssh)
	}
	if snell == nil || snell["version"] != 5 || snell["psk"] != "Abc123Abc123Abc123" {
		t.Fatalf("snell node: %v", snell)
	}
	joined := strings.Join(doc.Rules, "\n")
	for _, want := range []string{"PROCESS-NAME,ckssh,DIRECT", "IP-CIDR,203.0.113.7/32,DIRECT,no-resolve", "MATCH,CK"} {
		if !strings.Contains(joined, want) {
			t.Errorf("missing rule %q in\n%s", want, joined)
		}
	}
	// the same account imported again keeps its local port
	port := ssh["port"]
	w2 := httptest.NewRecorder()
	d.handleSub(w2, httptest.NewRequest("GET", "/sub?url="+url.QueryEscape(text), nil))
	if !strings.Contains(w2.Body.String(), "port: "+strings.TrimSpace(strings.Split(strings.Split(w.Body.String(), "port: ")[1], "\n")[0])) {
		t.Fatalf("port changed on re-import (was %v)", port)
	}
}
