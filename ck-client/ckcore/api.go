package ckcore

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"time"

	"ckclient/netinfo"
)

// Dial opens a TCP connection through the tunnel (used by the dashboard tests).
func (e *Engine) Dial(hostport string) (net.Conn, error) {
	if e.out == nil {
		return nil, net.ErrClosed
	}
	return e.out.dialTCP(hostport)
}

// apiHandler serves the dashboard tests of the Android UI process, which is excluded from the VPN
// and so cannot measure the tunnel itself: /ip, /site?host=..., /unlock?name=...
func apiHandler(dial netinfo.DialFn) http.Handler {
	mux := http.NewServeMux()
	reply := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/ip", func(w http.ResponseWriter, r *http.Request) {
		ip, err := netinfo.FetchIPInfo(dial)
		if err != nil {
			reply(w, map[string]any{"ok": false, "err": err.Error()})
			return
		}
		reply(w, map[string]any{"ok": true, "ip": ip.IP, "country": ip.Country, "cc": ip.CC, "region": ip.Region, "city": ip.City,
			"tz": ip.TZ, "isp": ip.ISP, "org": ip.Org, "as": ip.AS})
	})
	mux.HandleFunc("/site", func(w http.ResponseWriter, r *http.Request) {
		host := r.URL.Query().Get("host")
		if !netinfo.SiteAllowed(host) {
			http.Error(w, "host not allowed", http.StatusBadRequest)
			return
		}
		ms, st, err := netinfo.SiteTest(dial, host)
		if err != nil {
			reply(w, map[string]any{"ok": false, "err": "failed"})
			return
		}
		reply(w, map[string]any{"ok": true, "ms": ms, "status": st})
	})
	mux.HandleFunc("/unlock", func(w http.ResponseWriter, r *http.Request) {
		s, ok := netinfo.UnlockByName(r.URL.Query().Get("name"))
		if !ok {
			http.Error(w, "unknown service", http.StatusBadRequest)
			return
		}
		res := netinfo.CheckUnlock(dial, s)
		reply(w, map[string]any{"state": res.State, "note": res.Note, "ms": res.Ms})
	})
	return mux
}

// serveAPI starts the loopback API on a random port behind a random token (the first path
// element), so only the app that read the "api" event can use it.
func (e *Engine) serveAPI() (port int, token string, stop func(), err error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, "", nil, err
	}
	var b [12]byte
	rand.Read(b[:])
	token = hex.EncodeToString(b[:])
	srv := &http.Server{Handler: http.StripPrefix("/"+token, apiHandler(e.Dial)), ReadHeaderTimeout: 10 * time.Second}
	go srv.Serve(ln)
	return ln.Addr().(*net.TCPAddr).Port, token, func() { srv.Close() }, nil
}
