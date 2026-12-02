// Package vless runs VLESS (Xray) accounts on the mihomo outbound: TCP, TLS, REALITY, XTLS Vision,
// WebSocket, HTTPUpgrade, gRPC, HTTP/2 and XHTTP, UDP with XUDP. This package turns a vless:// share
// link (or a Clash "type: vless" node) into mihomo's own option set and dials through it.
//
// It links GPL-3.0 code (github.com/metacubex/mihomo), like the Snell part (see ../LICENSE).
package vless

import (
	"errors"
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"
)

// Link is a parsed account.
type Link struct {
	Name   string
	Server string
	Port   int
	Map    map[string]any // Clash-style node ("type: vless")
}

// Tag is the short label the apps show next to the name, e.g. "VLESS reality vision".
func (l *Link) Tag() string {
	t := "VLESS"
	if rp, ok := l.Map["reality-opts"]; ok && rp != nil {
		t += " reality"
	} else if l.Map["tls"] == true {
		t += " tls"
	}
	if f, _ := l.Map["flow"].(string); strings.Contains(f, "vision") {
		t += " vision"
	}
	if n, _ := l.Map["network"].(string); n != "" && n != "tcp" {
		t += " " + n
	}
	return t
}

// IsLink reports whether s starts with vless://.
func IsLink(s string) bool {
	return strings.HasPrefix(strings.TrimSpace(strings.ToLower(s)), "vless://")
}

// ParseLink reads the share link format of Xray / 3x-ui / v2rayN:
//
//	vless://UUID@host:port?encryption=none&security=reality&sni=..&fp=chrome&pbk=..&sid=..&flow=xtls-rprx-vision&type=tcp#name
//	type: tcp | ws | httpupgrade | grpc | h2 (http) | xhttp (splithttp); security: none | tls | reality
func ParseLink(s string) (*Link, error) {
	u, err := url.Parse(strings.TrimSpace(s))
	if err != nil || !strings.EqualFold(u.Scheme, "vless") {
		return nil, errors.New("not a vless:// link")
	}
	uuid := u.User.Username()
	host := u.Hostname()
	port, err := strconv.Atoi(u.Port())
	if uuid == "" || host == "" || err != nil || port < 1 || port > 65535 {
		return nil, errors.New("the link needs uuid@host:port")
	}
	q := u.Query()
	get := func(k string) string { return strings.TrimSpace(q.Get(k)) }
	truthy := func(k string) bool { v := strings.ToLower(get(k)); return v == "1" || v == "true" }

	m := map[string]any{"type": "vless", "server": host, "port": port, "uuid": uuid, "udp": true, "xudp": true}
	name := u.Fragment
	if name == "" {
		name = "VLESS-" + host
	}
	m["name"] = name

	if f := get("flow"); f != "" {
		m["flow"] = f
	}
	if e := get("encryption"); e != "" && e != "none" {
		m["encryption"] = e
	}
	sec := strings.ToLower(get("security"))
	switch sec {
	case "", "none":
	case "tls", "reality":
		m["tls"] = true
		sni := get("sni")
		if sni == "" {
			sni = get("peer")
		}
		if sni != "" {
			m["servername"] = sni
		}
		if fp := get("fp"); fp != "" {
			m["client-fingerprint"] = fp
		}
		if a := get("alpn"); a != "" {
			m["alpn"] = splitList(a)
		}
		if truthy("allowInsecure") || truthy("insecure") {
			m["skip-cert-verify"] = true
		}
		if sec == "reality" {
			pbk := get("pbk")
			if pbk == "" {
				return nil, errors.New("REALITY needs pbk (the server's public key)")
			}
			if m["client-fingerprint"] == nil {
				m["client-fingerprint"] = "chrome"
			}
			// Current Xray servers refuse a ClientHello without the X25519MLKEM768 key share as an
			// "outdated client" and answer it with the camouflage site: REALITY authentication fails
			m["reality-opts"] = map[string]any{"public-key": pbk, "short-id": get("sid"), "support-x25519mlkem768": true}
		}
	default:
		return nil, fmt.Errorf("security %q is not supported", sec)
	}

	typ := strings.ToLower(get("type"))
	hostHdr, path := get("host"), get("path")
	switch typ {
	case "", "tcp", "raw":
		m["network"] = "tcp"
		if strings.EqualFold(get("headerType"), "http") {
			return nil, errors.New("TCP with an HTTP header (headerType=http) is not supported")
		}
	case "ws":
		m["network"] = "ws"
		ws := map[string]any{"path": orDefault(path, "/")}
		if hostHdr != "" {
			ws["headers"] = map[string]any{"Host": hostHdr}
		}
		m["ws-opts"] = ws
	case "httpupgrade":
		m["network"] = "ws"
		ws := map[string]any{"path": orDefault(path, "/"), "v2ray-http-upgrade": true}
		if hostHdr != "" {
			ws["headers"] = map[string]any{"Host": hostHdr}
		}
		m["ws-opts"] = ws
	case "grpc":
		m["network"] = "grpc"
		m["grpc-opts"] = map[string]any{"grpc-service-name": get("serviceName")}
	case "h2", "http":
		m["network"] = "h2"
		h2 := map[string]any{"path": orDefault(path, "/")}
		if hostHdr != "" {
			h2["host"] = splitList(hostHdr)
		}
		m["h2-opts"] = h2
	case "xhttp", "splithttp":
		m["network"] = "xhttp"
		x := map[string]any{"path": orDefault(path, "/")}
		if hostHdr != "" {
			x["host"] = hostHdr
		}
		if md := get("mode"); md != "" {
			x["mode"] = md
		}
		m["xhttp-opts"] = x
	default:
		return nil, fmt.Errorf("transport %q is not supported (tcp, ws, httpupgrade, grpc, h2, xhttp are)", typ)
	}
	return &Link{Name: name, Server: host, Port: port, Map: m}, nil
}

func splitList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func orDefault(v, d string) string {
	if v == "" {
		return d
	}
	return v
}

// withDialAddr returns a copy of the node that connects to ip while keeping the original name for
// TLS (SNI) and the HTTP Host headers: the name is resolved BEFORE the tunnel exists.
func withDialAddr(m map[string]any, ip string) map[string]any {
	c := map[string]any{}
	for k, v := range m {
		c[k] = v
	}
	host, _ := m["server"].(string)
	if ip == "" || ip == host || net.ParseIP(host) != nil {
		return c
	}
	c["server"] = ip
	if c["tls"] == true && c["servername"] == nil {
		c["servername"] = host
	}
	for _, k := range []string{"ws-opts", "xhttp-opts"} {
		if o, ok := c[k].(map[string]any); ok {
			o = copyMap(o)
			if k == "ws-opts" {
				h, _ := o["headers"].(map[string]any)
				h = copyMap(h)
				if h["Host"] == nil {
					h["Host"] = host
				}
				o["headers"] = h
			} else if o["host"] == nil {
				o["host"] = host
			}
			c[k] = o
		}
	}
	if o, ok := c["h2-opts"].(map[string]any); ok && o["host"] == nil {
		o = copyMap(o)
		o["host"] = []string{host}
		c["h2-opts"] = o
	}
	return c
}

func copyMap(m map[string]any) map[string]any {
	c := map[string]any{}
	for k, v := range m {
		c[k] = v
	}
	return c
}

// Describe lists the settings the client will use, for the log. The public key is shortened and the
// account id is left out, so the line can be compared with the server's settings and pasted safely.
func (l *Link) Describe() string {
	m := l.Map
	s := fmt.Sprintf("VLESS %s:%d network=%v", l.Server, l.Port, m["network"])
	if f, _ := m["flow"].(string); f != "" {
		s += " flow=" + f
	}
	if sn, _ := m["servername"].(string); sn != "" {
		s += " sni=" + sn
	}
	if fp, _ := m["client-fingerprint"].(string); fp != "" {
		s += " fp=" + fp
	}
	if ro, ok := m["reality-opts"].(map[string]any); ok {
		pbk, _ := ro["public-key"].(string)
		if len(pbk) > 8 {
			pbk = pbk[:4] + "..." + pbk[len(pbk)-4:]
		}
		s += fmt.Sprintf(" reality pbk=%s sid=%v", pbk, ro["short-id"])
	}
	return s
}
