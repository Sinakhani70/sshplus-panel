// Command ckssh is the SSH/Snell sidecar of the Clash Verge based CK Client.
//
// Clash/mihomo has no SSH outbound, so every SSH account is exposed to it as a local SOCKS5
// proxy (TCP + UDP over UDPGW). ckssh also turns the CK.VPN panel's subscription link (or ssh://
// links) into a Clash profile that points at those proxies, so it can be imported into Clash Verge
// like any other subscription:
//
//	ckssh serve                       # loopback API on 127.0.0.1:19761
//	http://127.0.0.1:19761/sub?url=<panel subscription link or ssh:// links, URL-encoded>
//
// ckssh itself must not be captured by the TUN device, so the generated profile starts with
// PROCESS-NAME,ckssh -> DIRECT and DIRECT rules for the servers.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"

	"gopkg.in/yaml.v3"

	"ckclient/ckcore"
)

const firstPort = 19800

// entry is one saved account: the profile JSON of ckcore plus the local port that fronts it.
type entry struct {
	Port    int             `json:"port"`
	Profile json.RawMessage `json:"profile"`
}

type meta struct {
	Name         string `json:"name"`
	Type         string `json:"type"`
	Host         string `json:"host"`
	Port         int    `json:"port"`
	PSK          string `json:"psk"`
	Obfs         string `json:"obfs"`
	ObfsHost     string `json:"obfsHost"`
	SnellVersion int    `json:"snellVersion"`
	UdpgwEnabled bool   `json:"udpgwEnabled"`
}

type daemon struct {
	mu      sync.Mutex
	path    string
	entries map[string]*entry // by profile name
	proxies map[string]*ckcore.SocksProxy
}

func main() {
	dir := flag.String("dir", defaultDir(), "state directory")
	addr := flag.String("addr", "127.0.0.1:19761", "loopback API address")
	flag.Parse()
	if flag.Arg(0) != "serve" && flag.NArg() != 0 {
		fmt.Fprintln(os.Stderr, "usage: ckssh [-dir D] [-addr A] serve")
		os.Exit(2)
	}
	if err := os.MkdirAll(*dir, 0o700); err != nil {
		log.Fatal(err)
	}
	d := &daemon{path: filepath.Join(*dir, "ckssh.json"), entries: map[string]*entry{}, proxies: map[string]*ckcore.SocksProxy{}}
	d.load()
	for name := range d.entries {
		d.serve(name)
	}
	if h, _, _ := net.SplitHostPort(*addr); h != "127.0.0.1" && h != "localhost" {
		log.Fatal("the API must listen on loopback only")
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/sub", d.handleSub)
	mux.HandleFunc("/status", d.handleStatus)
	srv := &http.Server{Addr: *addr, Handler: guard(mux, *addr), ReadHeaderTimeout: 10 * time.Second}
	log.Printf("ckssh listening on http://%s", *addr)
	log.Fatal(srv.ListenAndServe())
}

func defaultDir() string {
	if d, err := os.UserConfigDir(); err == nil {
		return filepath.Join(d, "CK Client", "ckssh")
	}
	return "ckssh-data"
}

// guard refuses requests whose Host header is not the loopback address (DNS-rebinding defence).
func guard(h http.Handler, addr string) http.Handler {
	_, port, _ := net.SplitHostPort(addr)
	ok := map[string]bool{"127.0.0.1:" + port: true, "localhost:" + port: true}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !ok[r.Host] {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		h.ServeHTTP(w, r)
	})
}

func (d *daemon) load() {
	b, err := os.ReadFile(d.path)
	if err != nil {
		return
	}
	json.Unmarshal(b, &d.entries)
}

func (d *daemon) save() {
	b, _ := json.MarshalIndent(d.entries, "", "  ")
	os.WriteFile(d.path, b, 0o600) // holds passwords: owner only
}

// serve (re)starts the SOCKS5 listener of an SSH account. d.mu must be held or the caller alone.
func (d *daemon) serve(name string) {
	e := d.entries[name]
	var m meta
	json.Unmarshal(e.Profile, &m)
	if m.Type == "snell" {
		return // mihomo speaks Snell itself
	}
	if old := d.proxies[name]; old != nil {
		old.Close()
	}
	sp, err := ckcore.StartSocks(string(e.Profile), fmt.Sprintf("127.0.0.1:%d", e.Port), func(f string, a ...any) { log.Printf(f, a...) })
	if err != nil {
		log.Printf("%s: %v", name, err)
		return
	}
	sp.OnHostKey(func(fp string) {
		d.mu.Lock()
		defer d.mu.Unlock()
		var raw map[string]any
		json.Unmarshal(e.Profile, &raw)
		raw["hostKey"] = fp
		e.Profile, _ = json.Marshal(raw)
		d.save()
	})
	d.proxies[name] = sp
}

func (d *daemon) nextPort() int {
	used := map[int]bool{}
	for _, e := range d.entries {
		used[e.Port] = true
	}
	p := firstPort
	for used[p] {
		p++
	}
	return p
}

func (d *daemon) handleSub(w http.ResponseWriter, r *http.Request) {
	text := r.URL.Query().Get("url")
	text, _ = url.QueryUnescape(text)
	pj, err := ckcore.ImportText(text)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	var raws []json.RawMessage
	json.Unmarshal([]byte(pj), &raws)
	d.mu.Lock()
	defer d.mu.Unlock()
	var names []string
	for _, raw := range raws {
		var m meta
		json.Unmarshal(raw, &m)
		if m.Name == "" {
			continue
		}
		names = append(names, m.Name)
		if old := d.entries[m.Name]; old != nil {
			var prev map[string]any
			json.Unmarshal(old.Profile, &prev)
			var cur map[string]any
			json.Unmarshal(raw, &cur)
			if hk, ok := prev["hostKey"]; ok && cur["hostKey"] == nil {
				cur["hostKey"] = hk // keep the pin of an account that is imported again
				raw, _ = json.Marshal(cur)
			}
			old.Profile = raw
		} else {
			d.entries[m.Name] = &entry{Port: d.nextPort(), Profile: raw}
		}
		d.serve(m.Name)
	}
	d.save()
	y, err := d.clashYAML(names)
	if err != nil {
		http.Error(w, err.Error(), 500)
		return
	}
	w.Header().Set("Content-Type", "text/yaml; charset=utf-8")
	w.Header().Set("Profile-Title", "CK.VPN")
	w.Write(y)
}

// clashYAML builds a Clash profile for the named accounts.
func (d *daemon) clashYAML(names []string) ([]byte, error) {
	var proxies []map[string]any
	var order []string
	var rules []string
	rules = append(rules, "PROCESS-NAME,ckssh.exe,DIRECT", "PROCESS-NAME,ckssh,DIRECT")
	seen := map[string]bool{}
	for _, name := range names {
		e := d.entries[name]
		if e == nil {
			continue
		}
		var m meta
		json.Unmarshal(e.Profile, &m)
		if m.Type == "snell" {
			ver := m.SnellVersion
			if ver == 0 {
				ver = 5
			}
			px := map[string]any{"name": name, "type": "snell", "server": m.Host, "port": m.Port, "psk": m.PSK, "version": ver, "udp": ver >= 3}
			if m.Obfs != "" {
				host := m.ObfsHost
				if host == "" {
					host = "bing.com"
				}
				px["obfs-opts"] = map[string]any{"mode": m.Obfs, "host": host}
			}
			proxies = append(proxies, px)
		} else {
			proxies = append(proxies, map[string]any{"name": name, "type": "socks5", "server": "127.0.0.1", "port": e.Port, "udp": m.UdpgwEnabled})
			if !seen[m.Host] {
				seen[m.Host] = true
				if ip := net.ParseIP(m.Host); ip != nil {
					rules = append(rules, "IP-CIDR,"+m.Host+"/32,DIRECT,no-resolve")
				} else {
					rules = append(rules, "DOMAIN,"+m.Host+",DIRECT")
				}
			}
		}
		order = append(order, name)
	}
	if len(proxies) == 0 {
		return nil, fmt.Errorf("no usable accounts")
	}
	sort.Strings(rules[2:])
	rules = append(rules, "MATCH,CK")
	doc := map[string]any{
		"proxies":      proxies,
		"proxy-groups": []map[string]any{{"name": "CK", "type": "select", "proxies": append(append([]string{}, order...), "DIRECT")}},
		"rules":        rules,
	}
	return yaml.Marshal(doc)
}

func (d *daemon) handleStatus(w http.ResponseWriter, r *http.Request) {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := map[string]any{}
	for name, sp := range d.proxies {
		up, down, ping, link := sp.Stats()
		out[name] = map[string]any{"up": up, "down": down, "pingMs": ping, "link": link, "port": d.entries[name].Port}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(out)
}
