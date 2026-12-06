// Package awg runs AmneziaWG (obfuscated WireGuard, protocol generations 1.x, 2.0 and 3.1) with the
// amneziawg-go engine, from the .conf file the CK.VPN panel hands out. The obfuscation keys are
// passed through to the engine as the tools (amneziawg-tools) do: Jc Jmin Jmax S1-S4 H1-H4 I1-I5,
// HeaderProtectionKey, ContentPaddingAddition, the timing keys.
package awg

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
)

// Config is one parsed AmneziaWG client configuration.
type Config struct {
	Name      string
	Private   string // base64
	Addresses []netip.Prefix
	DNS       []netip.Addr
	MTU       int
	Obf       [][2]string // engine key, value (UAPI form), in file order

	PublicKey, PresharedKey string // base64
	Endpoint                string // host:port
	AllowedIPs              []netip.Prefix
	Keepalive               int
}

// LooksLikeConf reports whether text is a WireGuard / AmneziaWG configuration file.
func LooksLikeConf(text string) bool {
	t := strings.ToLower(text)
	return strings.Contains(t, "[interface]") && strings.Contains(t, "[peer]") && strings.Contains(t, "privatekey")
}

// uapiKey maps a configuration key to the engine's key. ok=false: not an obfuscation / timing key.
var uapiKeys = map[string]string{
	"jc": "jc", "jmin": "jmin", "jmax": "jmax", "s1": "s1", "s2": "s2", "s3": "s3", "s4": "s4",
	"h1": "h1", "h2": "h2", "h3": "h3", "h4": "h4",
	"i1": "i1", "i2": "i2", "i3": "i3", "i4": "i4", "i5": "i5",
	"headerprotectionkey": "header_protection_key", "contentpaddingaddition": "content_padding_addition",
	"rekeyaftertime": "rekey_after_time", "rekeytimeout": "rekey_timeout", "rejectaftertime": "reject_after_time",
	"keepalivetimeout": "keepalive_timeout", "maxhandshakeattempts": "max_handshake_attempts",
}

// ignored keys: wg-quick scripting, and AmneziaWG options this engine does not implement.
var ignoredKeys = map[string]bool{
	"listenport": true, "table": true, "preup": true, "postup": true, "predown": true, "postdown": true,
	"saveconfig": true, "fwmark": true, "j1": true, "j2": true, "j3": true, "itime": true,
	"randomtrailers": true, "disablecookies": true,
}

// Parse reads a .conf file.
func Parse(text string) (*Config, error) {
	c := &Config{MTU: 1280}
	section := ""
	havePeer := false
	sc := bufio.NewScanner(strings.NewReader(text))
	sc.Buffer(make([]byte, 64<<10), 1<<20)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(line, "#") && c.Name == "" && section == "" {
			if n := strings.TrimSpace(strings.TrimPrefix(line, "#")); n != "" && !strings.Contains(n, "=") {
				c.Name = n
			}
		}
		if i := strings.Index(line, "#"); i >= 0 && !strings.Contains(line[:i], "=") { // comment line
			line = strings.TrimSpace(line[:i])
		}
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = strings.ToLower(strings.Trim(line, "[] "))
			if section == "peer" {
				if havePeer {
					return nil, errors.New("only one [Peer] is supported")
				}
				havePeer = true
			}
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			return nil, fmt.Errorf("bad line %q", line)
		}
		key, val := strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		switch section {
		case "interface":
			if err := c.iface(key, val); err != nil {
				return nil, err
			}
		case "peer":
			if err := c.peer(key, val); err != nil {
				return nil, err
			}
		default:
			return nil, fmt.Errorf("%q outside of a section", line)
		}
	}
	if c.Private == "" || c.PublicKey == "" || c.Endpoint == "" {
		return nil, errors.New("the configuration needs [Interface] PrivateKey and [Peer] PublicKey + Endpoint")
	}
	if len(c.Addresses) == 0 {
		return nil, errors.New("[Interface] Address is missing")
	}
	if len(c.AllowedIPs) == 0 {
		c.AllowedIPs = []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")}
	}
	return c, nil
}

func (c *Config) iface(key, val string) error {
	switch key {
	case "privatekey":
		if _, err := key32(val); err != nil {
			return fmt.Errorf("PrivateKey: %w", err)
		}
		c.Private = val
	case "address":
		for _, p := range split(val) {
			pf, err := parsePrefix(p)
			if err != nil {
				return fmt.Errorf("Address %q: %w", p, err)
			}
			c.Addresses = append(c.Addresses, pf)
		}
	case "dns":
		for _, p := range split(val) {
			if a, err := netip.ParseAddr(p); err == nil {
				c.DNS = append(c.DNS, a)
			} // search domains are ignored
		}
	case "mtu":
		n, err := strconv.Atoi(val)
		if err != nil || n < 576 || n > 1500 {
			return fmt.Errorf("MTU %q", val)
		}
		c.MTU = n
	default:
		if ignoredKeys[key] {
			return nil
		}
		uk, ok := uapiKeys[key]
		if !ok {
			return fmt.Errorf("unknown [Interface] key %q", key)
		}
		if key == "headerprotectionkey" {
			b, err := key32(val)
			if err != nil {
				return fmt.Errorf("HeaderProtectionKey: %w", err)
			}
			val = hex.EncodeToString(b)
		}
		c.Obf = append(c.Obf, [2]string{uk, val})
	}
	return nil
}

func (c *Config) peer(key, val string) error {
	switch key {
	case "publickey":
		if _, err := key32(val); err != nil {
			return fmt.Errorf("PublicKey: %w", err)
		}
		c.PublicKey = val
	case "presharedkey":
		if _, err := key32(val); err != nil {
			return fmt.Errorf("PresharedKey: %w", err)
		}
		c.PresharedKey = val
	case "endpoint":
		if _, _, err := net.SplitHostPort(val); err != nil {
			return fmt.Errorf("Endpoint %q: %w", val, err)
		}
		c.Endpoint = val
	case "allowedips":
		for _, p := range split(val) {
			pf, err := parsePrefix(p)
			if err != nil {
				return fmt.Errorf("AllowedIPs %q: %w", p, err)
			}
			c.AllowedIPs = append(c.AllowedIPs, pf)
		}
	case "persistentkeepalive":
		if val != "off" {
			n, err := strconv.Atoi(val)
			if err != nil || n < 0 || n > 65535 {
				return fmt.Errorf("PersistentKeepalive %q", val)
			}
			c.Keepalive = n
		}
	}
	return nil
}

func split(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func parsePrefix(s string) (netip.Prefix, error) {
	if strings.Contains(s, "/") {
		return netip.ParsePrefix(s)
	}
	a, err := netip.ParseAddr(s)
	if err != nil {
		return netip.Prefix{}, err
	}
	return netip.PrefixFrom(a, a.BitLen()), nil
}

func key32(b64 string) ([]byte, error) {
	b, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(b) != 32 {
		return nil, errors.New("not a 32-byte base64 key")
	}
	return b, nil
}

// Protocol is what the apps show: "WireGuard" for a file without obfuscation keys, otherwise
// "AmneziaWG" and the generation. The engine is the same; plain WireGuard works with any WireGuard server.
func (c *Config) Protocol() string {
	if len(c.Obf) == 0 {
		return "WireGuard"
	}
	return "AmneziaWG " + c.Version()
}

// Version names the protocol generation the file asks for: "3.1" (HeaderProtectionKey or
// ContentPaddingAddition), "2.0" (S3/S4 or ranges in H1-H4), "1.x" otherwise.
func (c *Config) Version() string {
	has := map[string]string{}
	for _, kv := range c.Obf {
		has[kv[0]] = kv[1]
	}
	if has["header_protection_key"] != "" || has["content_padding_addition"] != "" {
		return "3.1"
	}
	if has["s3"] != "" || has["s4"] != "" || strings.Contains(has["h1"], "-") {
		return "2.0"
	}
	return "1.x"
}

// UAPI renders the configuration for the engine's IpcSet. endpointIP is the resolved address of
// the server (resolve it BEFORE the tunnel exists: afterwards the name could only be resolved
// through the tunnel it is needed for).
func (c *Config) UAPI(endpointIP netip.Addr) (string, error) {
	priv, err := key32(c.Private)
	if err != nil {
		return "", err
	}
	pub, err := key32(c.PublicKey)
	if err != nil {
		return "", err
	}
	_, port, err := net.SplitHostPort(c.Endpoint)
	if err != nil {
		return "", err
	}
	var b strings.Builder
	fmt.Fprintf(&b, "private_key=%s\n", hex.EncodeToString(priv))
	for _, kv := range c.Obf {
		fmt.Fprintf(&b, "%s=%s\n", kv[0], kv[1])
	}
	fmt.Fprintf(&b, "replace_peers=true\npublic_key=%s\n", hex.EncodeToString(pub))
	if c.PresharedKey != "" {
		psk, _ := key32(c.PresharedKey)
		fmt.Fprintf(&b, "preshared_key=%s\n", hex.EncodeToString(psk))
	}
	fmt.Fprintf(&b, "endpoint=%s\n", net.JoinHostPort(endpointIP.String(), port))
	fmt.Fprintf(&b, "persistent_keepalive_interval=%d\nreplace_allowed_ips=true\n", c.Keepalive)
	for _, p := range c.AllowedIPs {
		fmt.Fprintf(&b, "allowed_ip=%s\n", p)
	}
	return b.String(), nil
}

// Host returns the host part of the endpoint.
func (c *Config) Host() string {
	h, _, _ := net.SplitHostPort(c.Endpoint)
	return h
}
