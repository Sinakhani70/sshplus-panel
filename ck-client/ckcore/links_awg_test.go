package ckcore

import (
	"encoding/base64"
	"testing"
)

// The panel's single link (v2.3.x) carries AmneziaWG / WireGuard accounts as awg:// lines next to the others.
func TestParseSingleLinkWithAwgLines(t *testing.T) {
	key := "4K8iMhqcQGWoXBlJdlWJvbe1d8tPDo/Gp8cQGwQx3Ug="
	conf := func(name string) string {
		return "# " + name + "\n[Interface]\nPrivateKey = " + key + "\nAddress = 10.8.0.2/32\n[Peer]\nPublicKey = " + key + "\nEndpoint = 1.2.3.4:51820\nAllowedIPs = 0.0.0.0/0\n"
	}
	lines := "ssh://u:p@example.com:22#a\nawg://" + base64.RawURLEncoding.EncodeToString([]byte(conf("AWG-u"))) +
		"\nawg://" + base64.RawURLEncoding.EncodeToString([]byte(conf("WG-u"))) + "\nhy2://u:pw@example.com:443/?sni=x&insecure=1#h\n"
	for name, text := range map[string]string{"plain": lines, "base64": base64.StdEncoding.EncodeToString([]byte(lines))} {
		ps := parse(t, text)
		if len(ps) != 4 || ps[1].Type != "awg" || ps[1].Name != "AWG-u" || ps[2].Name != "WG-u" || ps[3].Type != "hy2" {
			t.Fatalf("%s: %+v", name, ps)
		}
	}
}
