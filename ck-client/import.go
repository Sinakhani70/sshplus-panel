package main

import (
	"crypto/tls"
	"encoding/base64"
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

// Import of what the CK.VPN panel copies to the clipboard:
//   ssh://user:pass@host:port#name                         (plain, password percent-encoded)
//   ssh://BASE64(user:pass)@host:port#name                 (the panel's "base64 login" variant)
//   ssh://user:pass@host:443?security=tls&sni=dom#name     (SSH over TLS)
//   several of those, one per line, or the whole list base64-encoded (subscription body)
//   https://HOST:2053/s/<token>                             (subscription link: fetched from the panel)

// ImportFromText turns clipboard text into profiles. It fetches subscription
// links over the network, so call it off the UI thread.
func ImportFromText(text string) ([]*Profile, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return nil, errors.New("the clipboard is empty - copy a link from the panel first")
	}
	if !strings.Contains(text, "\n") && (strings.HasPrefix(text, "http://") || strings.HasPrefix(text, "https://")) {
		body, err := fetchSubscription(text)
		if err != nil {
			return nil, fmt.Errorf("could not fetch the subscription link: %w", err)
		}
		text = body
	}
	return ParseLinks(text)
}

// ParseLinks parses ssh:// links (plain text, or a base64 blob containing them).
// awgProfile builds a profile from the text of a .conf file.
func awgProfile(conf string) (*Profile, error) {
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
	p := &Profile{Type: "awg", Name: name, Host: c.Host(), Port: pn, Conf: conf, MTU: c.MTU, Mode: "vpn"}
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

func snellProfile(sp snell.Proxy) *Profile {
	p := &Profile{Type: "snell", Name: sp.Name, Host: sp.Host, Port: sp.Port, PSK: sp.PSK, Obfs: sp.Obfs, ObfsHost: sp.ObfsHost, SnellVersion: sp.Version}
	p.applyDefaults()
	return p
}

// ParseLinks understands ssh:// links (plain text or base64) and Surge-style Snell lines
// ("CK-Snell = snell, host, port, psk=..., version=5, obfs=tls").
func ParseLinks(text string) ([]*Profile, error) {
	if awg.LooksLikeConf(text) { // an AmneziaWG / WireGuard .conf file
		p, err := awgProfile(text)
		if err != nil {
			return nil, err
		}
		return []*Profile{p}, nil
	}
	text = strings.TrimSpace(text)
	var out []*Profile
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
		if strings.HasPrefix(line, "awg://") { // awg://BASE64URL(.conf): an AmneziaWG / WireGuard account inside a mixed link
			raw, err := base64.RawURLEncoding.DecodeString(strings.TrimRight(strings.TrimPrefix(line, "awg://"), "="))
			if err == nil {
				var p *Profile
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
			l, err := vless.ParseLink(line)
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			p := &Profile{Type: "vless", Name: l.Name, Host: l.Server, Port: l.Port, Link: line, Mode: "vpn"}
			p.applyDefaults()
			out = append(out, p)
			continue
		}
		if vless.IsHy2Link(line) {
			l, err := vless.ParseHy2Link(line)
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			p := &Profile{Type: "hy2", Name: l.Name, Host: l.Server, Port: l.Port, Link: line, Mode: "vpn"}
			p.applyDefaults()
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
		return nil, errors.New("no ssh://, vless:// or hysteria2:// link, Snell line or Snell YAML found - copy the account link (or the Snell line) from the panel, or open a .yaml file")
	}
	return out, nil
}

func parseLink(s string) (*Profile, error) {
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
	p := &Profile{Host: u.Hostname(), Port: port, User: user, Password: pass, UdpgwEnabled: true}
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

// fetchSubscription downloads the panel's subscription list. The panel's own
// certificate is usually self-signed, so a verified attempt is tried first and
// only then an unverified one (the link already carries the account password,
// so it must be one you copied from your own panel).
func fetchSubscription(raw string) (string, error) {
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

// storeImported saves parsed profiles; a profile that is the same account on
// the same server replaces the old one (keeping its other settings), otherwise
// a clashing name gets a numeric suffix. It returns the saved names.
func storeImported(st *Store, profs []*Profile) ([]string, error) {
	var names []string
	for _, p := range profs {
		if old := st.Get(p.Name); old != nil && old.Host == p.Host && old.Port == p.Port && old.User == p.User {
			old.Password, old.PrivateKey = p.Password, ""
			old.Transport, old.SNI = p.Transport, p.SNI
			old.PSK, old.Obfs, old.ObfsHost, old.SnellVersion = p.PSK, p.Obfs, p.ObfsHost, p.SnellVersion
			// VLESS / Hysteria 2 keep their whole link, AmneziaWG / WireGuard their whole .conf: a refreshed link must replace them
			if p.Link != "" {
				old.Link = p.Link
			}
			if p.Conf != "" {
				old.Conf, old.MTU, old.Address, old.DNS = p.Conf, p.MTU, p.Address, p.DNS
			}
			if err := st.Put(old); err != nil {
				return names, err
			}
			names = append(names, old.Name)
			continue
		}
		base, n := p.Name, 2
		for st.Get(p.Name) != nil {
			p.Name = fmt.Sprintf("%s (%d)", base, n)
			n++
		}
		if err := st.Put(p); err != nil {
			return names, err
		}
		names = append(names, p.Name)
	}
	return names, nil
}
