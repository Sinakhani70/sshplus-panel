// Package ckcore is the mobile core of CK Client: SSH tunnel + BadVPN UDPGW +
// a user-space TCP/IP stack, with a small API that gomobile can bind for iOS
// (and Android). All logic is shared with, and tested like, the Windows app.
//
// Build for iOS (needs macOS + Xcode):  gomobile bind -target ios -o Ckcore.xcframework ./ckcore
package ckcore

import "encoding/json"

// profile is one saved server connection (same JSON as the Windows app).
type profile struct {
	Name         string   `json:"name"`
	Type         string   `json:"type,omitempty"`     // "ssh" (default) or "snell"
	PSK          string   `json:"psk,omitempty"`      // snell: pre-shared key
	Obfs         string   `json:"obfs,omitempty"`     // snell: "", "http" or "tls"
	ObfsHost     string   `json:"obfsHost,omitempty"` // snell: obfs host / SNI (default bing.com)
	SnellVersion int      `json:"snellVersion,omitempty"`
	Host         string   `json:"host"`
	DialAddr     string   `json:"dialAddr,omitempty"` // optional resolved IP to connect to (Android resolves DNS before the VPN starts)
	Port         int      `json:"port"`
	User         string   `json:"user"`
	Password     string   `json:"password,omitempty"`
	PrivateKey   string   `json:"privateKey,omitempty"`
	Transport    string   `json:"transport"` // "direct" | "tls"
	SNI          string   `json:"sni,omitempty"`
	UdpgwEnabled bool     `json:"udpgwEnabled"`
	UdpgwAddr    string   `json:"udpgwAddr"`
	DNS          []string `json:"dns,omitempty"`
	PingTarget   string   `json:"pingTarget,omitempty"`
	HostKey      string   `json:"hostKey,omitempty"`
	Link         string   `json:"link,omitempty"`    // vless: the vless:// share link (holds the account id)
	Conf         string   `json:"conf,omitempty"`    // awg: the .conf text (holds the private key)
	Address      string   `json:"address,omitempty"` // awg: the tunnel address from the .conf (for the app's VPN interface)
	MTU          int      `json:"mtu,omitempty"`     // awg
}

func (p *profile) isSnell() bool { return p.Type == "snell" }
func (p *profile) isAWG() bool   { return p.Type == "awg" }
func (p *profile) isVLESS() bool { return p.Type == "vless" }
func (p *profile) isHY2() bool   { return p.Type == "hy2" }

func (p *profile) applyDefaults() {
	if p.Type == "" {
		p.Type = "ssh"
	}
	if p.Port == 0 {
		p.Port = 22
	}
	if p.Transport == "" {
		p.Transport = "direct"
	}
	if p.UdpgwAddr == "" {
		p.UdpgwAddr = "127.0.0.1:7300"
	}
	if p.PingTarget == "" {
		p.PingTarget = "1.1.1.1:443"
	}
	if len(p.DNS) == 0 {
		p.DNS = []string{"1.1.1.1", "8.8.8.8"}
	}
}

func parseProfileJSON(s string) (*profile, error) {
	var p profile
	if err := json.Unmarshal([]byte(s), &p); err != nil {
		return nil, err
	}
	p.applyDefaults()
	return &p, nil
}
