package snell

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// Proxy is one Snell entry read from a Surge-style line.
type Proxy struct {
	Name     string
	Host     string
	Port     int
	PSK      string
	Version  int
	Obfs     string // "", "http", "tls"
	ObfsHost string
}

// ParseSurge reads Surge-style proxy lines as the CK.VPN panel shows them:
//
//	CK-Snell = snell, 1.2.3.4, 20443, psk=abcdef..., version=5, obfs=tls
//
// Other lines (section headers, comments, other protocols) are ignored, so a
// pasted [Proxy] block works too.
func ParseSurge(text string) ([]Proxy, error) {
	var out []Proxy
	var firstErr error
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(strings.TrimRight(line, "\r"))
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") || strings.HasPrefix(line, "[") {
			continue
		}
		name, rest, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		fields := strings.Split(rest, ",")
		if len(fields) < 3 || strings.ToLower(strings.TrimSpace(fields[0])) != "snell" {
			continue
		}
		p, err := parseFields(strings.TrimSpace(name), fields[1:])
		if err != nil {
			if firstErr == nil {
				firstErr = fmt.Errorf("%s: %w", strings.TrimSpace(name), err)
			}
			continue
		}
		out = append(out, p)
	}
	if len(out) == 0 {
		if firstErr != nil {
			return nil, firstErr
		}
		return nil, errors.New("no Snell line found")
	}
	return out, nil
}

func parseFields(name string, f []string) (Proxy, error) {
	p := Proxy{Name: name, Host: strings.Trim(strings.TrimSpace(f[0]), `"`), Version: 5}
	port, err := strconv.Atoi(strings.TrimSpace(f[1]))
	if err != nil || port < 1 || port > 65535 {
		return p, errors.New("bad port")
	}
	p.Port = port
	if p.Host == "" {
		return p, errors.New("missing host")
	}
	for _, kv := range f[2:] {
		k, v, ok := strings.Cut(kv, "=")
		if !ok {
			continue
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.Trim(strings.TrimSpace(v), `"`)
		switch k {
		case "psk":
			p.PSK = v
		case "version":
			n, err := strconv.Atoi(v)
			if err != nil || n < 1 || n > 9 {
				return p, errors.New("bad version")
			}
			if n != 4 && n != 5 {
				return p, fmt.Errorf("Snell v%d is not supported: this app speaks v4/v5, the versions of the CK.VPN panel", n)
			}
			p.Version = n
		case "obfs":
			switch strings.ToLower(v) {
			case "http", "tls":
				p.Obfs = strings.ToLower(v)
			case "", "off", "none":
			default:
				return p, errors.New("unknown obfs " + v)
			}
		case "obfs-host", "obfs-hostname":
			p.ObfsHost = v
		}
	}
	if p.PSK == "" {
		return p, errors.New("missing psk")
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("snell-%s-%d", p.Host, p.Port)
	}
	return p, nil
}
