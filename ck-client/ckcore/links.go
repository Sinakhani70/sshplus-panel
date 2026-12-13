package ckcore

import (
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"ckclient/awg"
	"ckclient/snell"
	"ckclient/vless"
)

// ImportText turns text copied from the CK.VPN panel into profiles and returns
// them as a JSON array. It accepts ssh:// links (plain, base64 login, TLS with
// ?security=tls&sni=), several of them (one per line, or base64 of the list)
// and the panel's subscription URL https://HOST:2053/s/<token> (fetched here,
// so call it off the UI thread).
func ImportText(text string) (string, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return "", errors.New("the clipboard is empty - copy a link from the panel first")
	}
	if !strings.Contains(text, "\n") && (strings.HasPrefix(text, "http://") || strings.HasPrefix(text, "https://")) {
		body, err := FetchSubscription(text)
		if err != nil {
			return "", fmt.Errorf("could not fetch the subscription link: %w", err)
		}
		text = body
	}
	ps, err := parseLinks(text)
	if err != nil {
		return "", err
	}
	b, _ := json.Marshal(ps)
	return string(b), nil
}

// ParseLinks parses ssh:// links only (no network) and returns a JSON array.
func ParseLinks(text string) (string, error) {
	ps, err := parseLinks(text)
	if err != nil {
		return "", err
	}
	b, _ := json.Marshal(ps)
	return string(b), nil
}

// AWGProfile builds a profile from a .conf file's text.
func awgProfile(conf string) (*profile, error) {
	c, err := awg.Parse(conf)
	if err != nil {
		return nil, fmt.Errorf("AmneziaWG configuration: %w", err)
	}
	_, port, _ := net.SplitHostPort(c.Endpoint)
	pn, _ := strconv.Atoi(port)
	name := c.Name
	if name == "" {
		name = "AWG-" + c.Host()
	}
	p := &profile{Type: "awg", Name: name, Host: c.Host(), Port: pn, Conf: conf, MTU: c.MTU}
	for _, a := range c.Addresses {
		if a.Addr().Is4() {
			p.Address = a.String()
			break
		}
	}
	for _, d := range c.DNS {
		p.DNS = append(p.DNS, d.String())
	}
	p.applyDefaults()
	return p, nil
}

// vlessProfile builds a profile from a vless:// share link.
func vlessProfile(link string) (*profile, error) {
	l, err := vless.ParseLink(link)
	if err != nil {
		return nil, err
	}
	p := &profile{Type: "vless", Name: l.Name, Host: l.Server, Port: l.Port, Link: link}
	p.applyDefaults()
	return p, nil
}

// hy2Profile builds a profile from a hysteria2:// (hy2://) share link.
func hy2Profile(link string) (*profile, error) {
	l, err := vless.ParseHy2Link(link)
	if err != nil {
		return nil, err
	}
	p := &profile{Type: "hy2", Name: l.Name, Host: l.Server, Port: l.Port, Link: link}
	p.applyDefaults()
	return p, nil
}

func snellProfile(sp snell.Proxy) *profile {
	p := &profile{Type: "snell", Name: sp.Name, Host: sp.Host, Port: sp.Port, PSK: sp.PSK, Obfs: sp.Obfs, ObfsHost: sp.ObfsHost, SnellVersion: sp.Version}
	p.applyDefaults()
	return p
}

// parseLinks understands ssh:// links (plain text or base64) and Surge-style
// Snell lines ("CK-Snell = snell, host, port, psk=..., version=5, obfs=tls").
func parseLinks(text string) ([]*profile, error) {
	text = strings.TrimSpace(text)
	var out []*profile
	if awg.LooksLikeConf(text) { // an AmneziaWG / WireGuard .conf file
		p, err := awgProfile(text)
		if err != nil {
			return nil, err
		}
		return []*profile{p}, nil
	}
	if sps, err := snell.Parse(text); err == nil {
		for _, sp := range sps {
			out = append(out, snellProfile(sp))
		}
	}
	if !strings.Contains(text, "ssh://") && !strings.Contains(text, "vless://") && !strings.Contains(text, "hysteria2://") && !strings.Contains(text, "hy2://") && !strings.Contains(text, "awg://") && len(out) == 0 {
		if dec, ok := decodeB64(text); ok && (strings.Contains(dec, "ssh://") || strings.Contains(dec, "vless://") || strings.Contains(dec, "hysteria2://") || strings.Contains(dec, "hy2://") || strings.Contains(dec, "awg://")) {
			text = dec
		}
	}
	var firstErr error
	for _, line := range strings.FieldsFunc(text, func(r rune) bool { return r == '\n' || r == '\r' || r == ' ' || r == '\t' }) {
		if strings.HasPrefix(line, "awg://") { // awg://BASE64URL(.conf): an AmneziaWG / WireGuard account inside the panel's single link
			raw, err := base64.RawURLEncoding.DecodeString(strings.TrimRight(strings.TrimPrefix(line, "awg://"), "="))
			if err == nil {
				var p *profile
				if p, err = awgProfile(string(raw)); err == nil {
					out = append(out, p)
					continue
				}
			}
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		if vless.IsLink(line) {
			p, err := vlessProfile(line)
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			out = append(out, p)
			continue
		}
		if vless.IsHy2Link(line) {
			p, err := hy2Profile(line)
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			out = append(out, p)
			continue
		}
		if !strings.HasPrefix(line, "ssh://") {
			continue
		}
		p, err := parseLink(line)
		if err != nil {
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		out = append(out, p)
	}
	if len(out) == 0 {
		if firstErr != nil {
			return nil, firstErr
		}
		return nil, errors.New("no ssh://, vless://, hysteria2:// or awg:// link, Snell line or Snell YAML found - copy the account link (or the Snell line) from the panel, or open a .yaml file")
	}
	return out, nil
}

func parseLink(s string) (*profile, error) {
	u, err := url.Parse(s)
	if err != nil {
		return nil, fmt.Errorf("bad link: %w", err)
	}
	if u.Hostname() == "" || u.User == nil {
		return nil, errors.New("link has no host or login")
	}
	user := u.User.Username()
	pass, hasPass := u.User.Password()
	if !hasPass { // userinfo is base64("user:pass")
		dec, ok := decodeB64(user)
		if !ok || !strings.Contains(dec, ":") {
			return nil, errors.New("link has no password")
		}
		user, pass, _ = strings.Cut(dec, ":")
	}
	port := 22
	if ps := u.Port(); ps != "" {
		n, err := strconv.Atoi(ps)
		if err != nil || n < 1 || n > 65535 {
			return nil, errors.New("bad port in link")
		}
		port = n
	}
	p := &profile{Host: u.Hostname(), Port: port, User: user, Password: pass, UdpgwEnabled: true}
	q := u.Query()
	if q.Get("security") == "tls" {
		p.Transport = "tls"
		p.SNI = q.Get("sni")
	}
	p.Name = u.Fragment
	if p.Name == "" {
		p.Name = fmt.Sprintf("%s@%s:%d", user, p.Host, port)
	}
	p.applyDefaults()
	return p, nil
}

func decodeB64(s string) (string, bool) {
	s = strings.Map(func(r rune) rune {
		if r == '\n' || r == '\r' || r == ' ' || r == '\t' {
			return -1
		}
		return r
	}, s)
	if s == "" {
		return "", false
	}
	for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
		if b, err := enc.DecodeString(s); err == nil {
			return string(b), true
		}
	}
	return "", false
}

// FetchSubscription downloads the panel's subscription list. The panel's own
// certificate is usually self-signed, so a verified attempt is tried first and
// then an unverified one (the link carries the account password: use only a
// link copied from your own panel).
func FetchSubscription(raw string) (string, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	q := u.Query()
	q.Set("fmt", "plain")
	u.RawQuery = q.Encode()
	get := func(insecure bool) (string, error) {
		cl := &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{
			TLSClientConfig: &tls.Config{InsecureSkipVerify: insecure},
		}}
		resp, err := cl.Get(u.String())
		if err != nil {
			return "", err
		}
		defer resp.Body.Close()
		if resp.StatusCode != 200 {
			return "", fmt.Errorf("the panel answered HTTP %d (wrong or expired link?)", resp.StatusCode)
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		return string(b), err
	}
	body, err := get(false)
	if err != nil && u.Scheme == "https" {
		body, err = get(true)
	}
	return body, err
}
