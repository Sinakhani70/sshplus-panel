package vless

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/common/structure"
)

// Hysteria 2 runs on the same mihomo outbound plumbing as VLESS (QUIC, UDP port; TCP and UDP flows).
// The share link format is the official one:
//
//	hysteria2://[auth@]host[:port[,port-range...]]/?sni=..&insecure=1&obfs=salamander&obfs-password=..&pinSHA256=..&mport=20000-30000#name
//
// "hy2://" is accepted as well. The auth part is the password (user:password stays one string).

// IsHy2Link reports whether s starts with hysteria2:// or hy2://.
func IsHy2Link(s string) bool {
	t := strings.ToLower(strings.TrimSpace(s))
	return strings.HasPrefix(t, "hysteria2://") || strings.HasPrefix(t, "hy2://")
}

// ParseHy2Link turns a Hysteria 2 link into a Clash-style node ("type: hysteria2").
func ParseHy2Link(s string) (*Link, error) {
	s = strings.TrimSpace(s)
	if !IsHy2Link(s) {
		return nil, errors.New("not a hysteria2:// link")
	}
	rest := s[strings.Index(s, "://")+3:]
	// the official format allows a list or range of ports in the authority ("host:1234,5000-6000")
	auth := rest
	if i := strings.IndexAny(rest, "/?#"); i >= 0 {
		auth = rest[:i]
	}
	ports := ""
	if i := strings.LastIndex(auth, ":"); i >= 0 && !strings.HasSuffix(auth, "]") {
		if p := auth[i+1:]; strings.ContainsAny(p, ",-") {
			ports = p
			first := strings.FieldsFunc(p, func(r rune) bool { return r == ',' || r == '-' })
			if len(first) == 0 {
				return nil, errors.New("bad port list")
			}
			rest = auth[:i+1] + first[0] + rest[len(auth):]
		}
	}
	u, err := url.Parse("hysteria2://" + rest)
	if err != nil {
		return nil, fmt.Errorf("bad link: %w", err)
	}
	host := u.Hostname()
	port := 443
	if u.Port() != "" {
		if port, err = strconv.Atoi(u.Port()); err != nil || port < 1 || port > 65535 {
			return nil, errors.New("bad port")
		}
	}
	if host == "" {
		return nil, errors.New("the link needs host:port")
	}
	pass := ""
	if u.User != nil {
		pass = u.User.Username()
		if p, ok := u.User.Password(); ok {
			pass += ":" + p
		}
	}
	q := u.Query()
	get := func(k string) string { return strings.TrimSpace(q.Get(k)) }
	truthy := func(k string) bool { v := strings.ToLower(get(k)); return v == "1" || v == "true" }

	m := map[string]any{"type": "hysteria2", "server": host, "port": port, "password": pass}
	name := u.Fragment
	if name == "" {
		name = "Hysteria2-" + host
	}
	m["name"] = name
	if sni := get("sni"); sni != "" {
		m["sni"] = sni
	} else if sni := get("peer"); sni != "" { // older links
		m["sni"] = sni
	}
	if truthy("insecure") {
		m["skip-cert-verify"] = true
	}
	if o := strings.ToLower(get("obfs")); o != "" && o != "none" {
		if o != "salamander" && o != "gecko" {
			return nil, fmt.Errorf("obfs=%s is not supported (salamander or gecko)", o)
		}
		if get("obfs-password") == "" {
			return nil, errors.New("obfs needs obfs-password")
		}
		m["obfs"] = o
		m["obfs-password"] = get("obfs-password")
	}
	if pin := get("pinSHA256"); pin != "" {
		m["fingerprint"] = pin
	}
	if mp := get("mport"); mp != "" {
		ports = mp
	}
	if ports != "" {
		m["ports"] = ports
	}
	if a := get("alpn"); a != "" {
		m["alpn"] = strings.Split(a, ",")
	}
	if up := get("up"); up != "" {
		m["up"] = up
	}
	if down := get("down"); down != "" {
		m["down"] = down
	}
	return &Link{Name: name, Server: host, Port: port, Map: m}, nil
}

// Hy2Tag is the short label for the app lists, e.g. "Hysteria2 salamander".
func Hy2Tag(l *Link) string {
	t := "Hysteria2"
	if o, _ := l.Map["obfs"].(string); o != "" {
		t += " " + o
	}
	return t
}

// NewHysteria2 builds the client from a "type: hysteria2" node; dialAddr (optional) is the server's resolved IP.
func NewHysteria2(node map[string]any, dialAddr string) (*Client, error) {
	m := map[string]any{}
	for k, v := range node {
		m[k] = v
	}
	host, _ := m["server"].(string)
	if dialAddr != "" && dialAddr != host && net.ParseIP(host) == nil {
		m["server"] = dialAddr
		if m["sni"] == nil {
			m["sni"] = host // the certificate is for the name, the socket goes to the address
		}
	}
	var opt outbound.Hysteria2Option
	dec := structure.NewDecoder(structure.Option{TagName: "proxy", WeaklyTypedInput: true, KeyReplacer: structure.DefaultKeyReplacer})
	if err := dec.Decode(m, &opt); err != nil {
		return nil, fmt.Errorf("Hysteria2 settings: %w", err)
	}
	a, err := outbound.NewHysteria2(opt)
	if err != nil {
		return nil, fmt.Errorf("Hysteria2: %w", err)
	}
	return &Client{a: a, addr: net.JoinHostPort(fmt.Sprint(m["server"]), fmt.Sprint(m["port"]))}, nil
}

// RoundTrip is the latency through the server: a tiny HTTP request to a public address, timed from the
// write to the first byte of the answer. (Timing the TCP "connect" through Hysteria 2 shows ~1 ms: the
// stream is opened lazily, nothing is sent until the first write.) The QUIC session is set up before the
// clock starts, so the number is the round trip, not the handshake; it includes the server's own hop to
// the target, which is a few ms for an anycast address.
func (c *Client) RoundTrip(ctx context.Context) (time.Duration, error) {
	var lastErr error
	for _, target := range []string{"1.1.1.1:80", "1.0.0.1:80"} {
		conn, err := c.DialTCP(ctx, target)
		if err != nil {
			lastErr = err
			continue
		}
		d, err := func() (time.Duration, error) {
			defer conn.Close()
			if dl, ok := ctx.Deadline(); ok {
				conn.SetDeadline(dl)
			}
			start := time.Now()
			if _, err := conn.Write([]byte("HEAD / HTTP/1.1\r\nHost: " + target + "\r\nConnection: close\r\n\r\n")); err != nil {
				return 0, err
			}
			var b [1]byte
			if _, err := io.ReadFull(conn, b[:]); err != nil {
				return 0, err
			}
			return time.Since(start), nil
		}()
		if err == nil {
			return d, nil
		}
		lastErr = err
	}
	return 0, lastErr
}

// ExplainHy2 turns the usual Hysteria 2 failures into advice.
func ExplainHy2(err error) string {
	s := err.Error()
	switch {
	case strings.Contains(s, "auth"):
		return s + " - the server refused the password: copy the link again from the server (the part before @)."
	case strings.Contains(s, "x509") || strings.Contains(s, "certificate"):
		return s + " - the server's certificate is not accepted: the SNI differs from the certificate's name, or it is self-signed (insecure=1 in the link accepts it; pinSHA256 pins it)."
	case strings.Contains(s, "timeout") || strings.Contains(s, "deadline") || strings.Contains(s, "no recent network activity"):
		return s + " - no answer on UDP: Hysteria 2 needs the server's UDP port open (firewall, cloud security group), and some networks block QUIC/UDP. With port hopping check the mport range."
	case strings.Contains(s, "obfs"):
		return s + " - check obfs and obfs-password: they must equal the server's."
	}
	return s
}
