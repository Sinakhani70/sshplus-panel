// Package netinfo holds the tunnel tests of the dashboard: exit-IP information, website timing,
// service reachability. Everything goes through a dial function (the tunnel), so the results describe
// the server side of the connection. Shared by the Windows app and the Android engine.
package netinfo

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	_ "image/png"
	"io"
	"net"
	"net/http"
	"strings"
	"time"
)

type DialFn func(hostport string) (net.Conn, error)

// HTTPGet fetches one URL through dial. It returns the status, up to 64 KB of the body and the
// time until the status line arrived.
func HTTPGet(dial DialFn, host, path string, useTLS bool, timeout time.Duration) (status int, body []byte, ms int64, err error) {
	port := "80"
	if useTLS {
		port = "443"
	}
	start := time.Now()
	raw, err := dial(net.JoinHostPort(host, port))
	if err != nil {
		return 0, nil, 0, err
	}
	defer raw.Close()
	raw.SetDeadline(time.Now().Add(timeout))
	var c net.Conn = raw
	if useTLS {
		tc := tls.Client(raw, &tls.Config{ServerName: host})
		if err := tc.Handshake(); err != nil {
			return 0, nil, 0, fmt.Errorf("TLS: %w", err)
		}
		c = tc
	}
	fmt.Fprintf(c, "GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) CKClient\r\nAccept: */*\r\nConnection: close\r\n\r\n", path, host)
	resp, err := http.ReadResponse(bufio.NewReader(c), nil)
	if err != nil {
		return 0, nil, 0, err
	}
	defer resp.Body.Close()
	ms = time.Since(start).Milliseconds()
	body, _ = io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	return resp.StatusCode, body, ms, nil
}

// IPInfo describes the address the internet sees (the tunnel's exit).
type IPInfo struct {
	IP, Country, CC, Region, City, TZ, ISP, Org, AS string
	Lat, Lon                                        float64
}

// FetchIPInfo asks ip-api.com (plain HTTP on purpose: its free plan has no HTTPS).
func FetchIPInfo(dial DialFn) (IPInfo, error) {
	st, body, _, err := HTTPGet(dial, "ip-api.com", "/json/?fields=status,message,country,countryCode,regionName,city,lat,lon,timezone,isp,org,as,query", false, 12*time.Second)
	if err != nil {
		return IPInfo{}, err
	}
	if st != 200 {
		return IPInfo{}, fmt.Errorf("ip-api.com answered HTTP %d", st)
	}
	var r struct {
		Status, Message, Country, CountryCode, RegionName, City, Timezone, ISP, Org, AS, Query string
		Lat, Lon                                                                               float64
	}
	if err := json.Unmarshal(body, &r); err != nil {
		return IPInfo{}, err
	}
	if r.Status != "success" {
		return IPInfo{}, errors.New("ip-api.com: " + r.Message)
	}
	return IPInfo{IP: r.Query, Country: r.Country, CC: r.CountryCode, Region: r.RegionName, City: r.City, TZ: r.Timezone, ISP: r.ISP, Org: r.Org, AS: r.AS, Lat: r.Lat, Lon: r.Lon}, nil
}

// SiteTest times "HTTPS to host through the tunnel" until the first response byte.
func SiteTest(dial DialFn, host string) (ms int64, status int, err error) {
	status, _, ms, err = HTTPGet(dial, host, "/", true, 12*time.Second)
	return
}

// UnlockService is one streaming / AI service of the unlock page.
type UnlockService struct{ Name, Host, Path string }

var UnlockServices = []UnlockService{
	{"ChatGPT", "chatgpt.com", "/"},
	{"Claude", "claude.ai", "/"},
	{"Gemini", "gemini.google.com", "/app"},
	{"Netflix", "www.netflix.com", "/"},
	{"Disney+", "www.disneyplus.com", "/"},
	{"Prime Video", "www.primevideo.com", "/"},
	{"Spotify", "open.spotify.com", "/"},
	{"TikTok", "www.tiktok.com", "/"},
	{"YouTube Premium", "www.youtube.com", "/premium"},
}

// UnlockResult: State is "ok", "blocked" or "failed".
type UnlockResult struct {
	State string
	Note  string
	Ms    int64
}

// CheckUnlock is a REACHABILITY check through the tunnel: can the service's front page be fetched
// (HTTP 2xx/3xx), is it refused (403/451, typical for a blocked country or address) or did the
// request fail. It does not decide whether a catalogue or a feature is available in the region.
func CheckUnlock(dial DialFn, s UnlockService) UnlockResult {
	st, _, ms, err := HTTPGet(dial, s.Host, s.Path, true, 15*time.Second)
	if err != nil {
		return UnlockResult{State: "failed", Note: err.Error()}
	}
	return UnlockResult{State: ClassifyStatus(st), Note: fmt.Sprintf("HTTP %d", st), Ms: ms}
}

func ClassifyStatus(st int) string {
	switch {
	case st >= 200 && st < 400:
		return "ok"
	case st == 403 || st == 451:
		return "blocked"
	}
	return "failed"
}

// FetchFlag downloads the country flag (PNG, ~2 KB) from flagcdn.com through the tunnel. Windows
// has no flag emoji, so the picture is drawn instead; cc is the ISO 3166 code ("TR").
func FetchFlag(dial DialFn, cc string, useTLS bool) (image.Image, error) {
	cc = strings.ToLower(strings.TrimSpace(cc))
	if len(cc) != 2 {
		return nil, errors.New("no country code")
	}
	st, body, _, err := HTTPGet(dial, "flagcdn.com", "/w80/"+cc+".png", useTLS, 10*time.Second)
	if err != nil {
		return nil, err
	}
	if st != 200 {
		return nil, fmt.Errorf("flagcdn.com answered HTTP %d", st)
	}
	img, _, err := image.Decode(bytes.NewReader(body))
	return img, err
}

// SiteHosts are the hosts of the "website tests" (the only ones a site test may contact).
var SiteHosts = []string{"www.apple.com", "github.com", "www.google.com", "www.youtube.com"}

// SiteAllowed reports whether host is one of the dashboard's test hosts.
func SiteAllowed(host string) bool {
	for _, h := range SiteHosts {
		if h == host {
			return true
		}
	}
	return false
}

// UnlockByName finds a service of the unlock page.
func UnlockByName(name string) (UnlockService, bool) {
	for _, s := range UnlockServices {
		if s.Name == name {
			return s, true
		}
	}
	return UnlockService{}, false
}
