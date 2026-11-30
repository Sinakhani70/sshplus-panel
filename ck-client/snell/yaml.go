package snell

import (
	"errors"
	"fmt"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// ParseYAML reads the Snell proxies of a Clash/mihomo style file:
//
//	proxies:
//	  - name: my-snell
//	    type: snell
//	    server: 1.2.3.4
//	    port: 443
//	    psk: secret
//	    version: 3            # 1-5, default 1
//	    obfs-opts: {mode: tls, host: bing.com}
//
// Entries of other types are ignored. A bare list of proxies is accepted too.
func ParseYAML(data []byte) ([]Proxy, error) {
	var doc any
	if err := yaml.Unmarshal(data, &doc); err != nil {
		return nil, fmt.Errorf("YAML: %w", err)
	}
	var list []any
	switch d := doc.(type) {
	case map[string]any:
		for _, key := range []string{"proxies", "Proxy", "proxy"} {
			if l, ok := d[key].([]any); ok {
				list = l
				break
			}
		}
	case []any:
		list = d
	}
	var out []Proxy
	var firstErr error
	for i, it := range list {
		m, ok := it.(map[string]any)
		if !ok || strings.ToLower(str(m["type"])) != "snell" {
			continue
		}
		p, err := fromYAML(m)
		if err != nil {
			if firstErr == nil {
				firstErr = fmt.Errorf("proxy #%d (%s): %w", i+1, str(m["name"]), err)
			}
			continue
		}
		out = append(out, p)
	}
	if len(out) == 0 {
		if firstErr != nil {
			return nil, firstErr
		}
		return nil, errors.New("no Snell proxy found in the YAML (looking for entries with type: snell)")
	}
	return out, nil
}

func str(v any) string {
	switch x := v.(type) {
	case nil:
		return ""
	case string:
		return strings.TrimSpace(x)
	case int:
		return strconv.Itoa(x)
	case int64:
		return strconv.FormatInt(x, 10)
	case float64:
		return strconv.FormatFloat(x, 'f', -1, 64)
	case bool:
		return strconv.FormatBool(x)
	}
	return fmt.Sprint(v)
}

func fromYAML(m map[string]any) (Proxy, error) {
	p := Proxy{Name: str(m["name"]), Host: str(m["server"]), PSK: str(m["psk"]), Version: 1}
	port, err := strconv.Atoi(str(m["port"]))
	if err != nil || port < 1 || port > 65535 {
		return p, errors.New("bad port")
	}
	p.Port = port
	if p.Host == "" {
		return p, errors.New("missing server")
	}
	if p.PSK == "" {
		return p, errors.New("missing psk")
	}
	if v := str(m["version"]); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil {
			return p, errors.New("bad version")
		}
		if err := checkVersion(n); err != nil {
			return p, err
		}
		p.Version = n
	}
	mode, host := str(m["obfs"]), str(m["obfs-host"])
	if oo, ok := m["obfs-opts"].(map[string]any); ok {
		if v := str(oo["mode"]); v != "" {
			mode = v
		}
		if v := str(oo["host"]); v != "" {
			host = v
		}
	}
	switch strings.ToLower(mode) {
	case "http", "tls":
		p.Obfs = strings.ToLower(mode)
	case "", "none", "off":
	default:
		return p, errors.New("unknown obfs mode " + mode)
	}
	p.ObfsHost = host
	if p.Name == "" {
		p.Name = fmt.Sprintf("snell-%s-%d", p.Host, p.Port)
	}
	return p, nil
}
