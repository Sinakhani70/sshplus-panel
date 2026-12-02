package main

import (
	"bufio"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync/atomic"
	"time"
)

// Everything here goes through the tunnel (the Outbound's DialTCP), so the results describe the
// server's side of the connection, in VPN mode and in proxy mode alike.

// activeTCP counts the TCP flows that are open right now (shown as "Active Connections").
var activeTCP atomic.Int64

type dialFn func(hostport string) (net.Conn, error)

// httpGet fetches one URL through dial. It returns the status, up to 64 KB of the body and the
// time until the status line arrived.
func httpGet(dial dialFn, host, path string, useTLS bool, timeout time.Duration) (status int, body []byte, ms int64, err error) {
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

// fetchIPInfo asks ip-api.com (plain HTTP on purpose: its free plan has no HTTPS).
func fetchIPInfo(dial dialFn) (IPInfo, error) {
	st, body, _, err := httpGet(dial, "ip-api.com", "/json/?fields=status,message,country,countryCode,regionName,city,lat,lon,timezone,isp,org,as,query", false, 12*time.Second)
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

// siteTest times "HTTPS to host through the tunnel" until the first response byte.
func siteTest(dial dialFn, host string) (ms int64, status int, err error) {
	status, _, ms, err = httpGet(dial, host, "/", true, 12*time.Second)
	return
}

// UnlockService is one streaming / AI service of the unlock page.
type UnlockService struct{ Name, Host, Path string }

var unlockServices = []UnlockService{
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

// checkUnlock is a REACHABILITY check through the tunnel: can the service's front page be fetched
// (HTTP 2xx/3xx), is it refused (403/451, typical for a blocked country or address) or did the
// request fail. It does not decide whether a catalogue or a feature is available in the region.
func checkUnlock(dial dialFn, s UnlockService) UnlockResult {
	st, _, ms, err := httpGet(dial, s.Host, s.Path, true, 15*time.Second)
	if err != nil {
		return UnlockResult{State: "failed", Note: err.Error()}
	}
	return UnlockResult{State: classifyStatus(st), Note: fmt.Sprintf("HTTP %d", st), Ms: ms}
}

func classifyStatus(st int) string {
	switch {
	case st >= 200 && st < 400:
		return "ok"
	case st == 403 || st == 451:
		return "blocked"
	}
	return "failed"
}
