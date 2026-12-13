package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"

	"github.com/lxn/walk"

	"ckclient/ckcore"
)

// probeRes is what "Ping all" found out about one profile.
type probeRes struct {
	Pending bool
	OK      bool
	Ms      int64
	Proto   string
	How     string
	Err     string
}

// label is the short text and colour shown on the profile's row.
func (r probeRes) label() (string, walk.Color) {
	switch {
	case r.Pending:
		return "...", cMuted
	case !r.OK:
		return "no answer", cErr
	case r.Ms > 400:
		return fmt.Sprintf("%d ms", r.Ms), cWarn
	}
	return fmt.Sprintf("%d ms", r.Ms), cOK
}

// pingAll measures every profile without connecting it (TCP connect for SSH / Snell / VLESS, a real
// handshake for WireGuard / AmneziaWG, a QUIC session for Hysteria 2), fills the rows as the answers
// arrive and then lists which protocols answer.
func (g *gui) pingAll() {
	if g.pingBusy {
		return
	}
	if len(g.profiles) == 0 {
		walk.MsgBox(g.mw, appName, "There are no profiles to ping. Import one first.", walk.MsgBoxIconInformation)
		return
	}
	if st := g.snap.State; st != "idle" {
		walk.MsgBox(g.mw, appName, "Disconnect first: while the VPN is up the probes would go through the tunnel and show wrong numbers.", walk.MsgBoxIconInformation)
		return
	}
	g.pingBtn.set("Pinging...", cCard, cMuted)
	g.pingBtn.enabled = false
	g.probeAll(func(profs []*Profile, results []probeRes) {
		g.pingBtn.enabled = true
		g.pingBtn.set("Ping all", cCard, cOK)
		walk.MsgBox(g.mw, appName, pingSummary(profs, results), walk.MsgBoxIconInformation)
	}, nil)
}

// probeAll measures every profile (see ckcore.ProbeStream), fills the rows as the answers arrive and calls
// done on the UI thread with all of them. progress (optional) gets the number of answers so far.
func (g *gui) probeAll(done func(profs []*Profile, results []probeRes), progress func(n, total int)) {
	profs := append([]*Profile(nil), g.profiles...)
	js, err := json.Marshal(profs)
	if err != nil {
		walk.MsgBox(g.mw, appName, err.Error(), walk.MsgBoxIconWarning)
		return
	}
	g.pingBusy = true
	g.pv.mu.Lock()
	g.pv.probe = map[string]probeRes{}
	for _, p := range profs {
		g.pv.probe[p.Name] = probeRes{Pending: true}
	}
	g.pv.mu.Unlock()
	g.pv.list.Invalidate()

	go func() {
		results := make([]probeRes, len(profs))
		got := 0
		_ = ckcore.ProbeStream(string(js), func(line string) {
			var r ckcore.ProbeResult
			if json.Unmarshal([]byte(line), &r) != nil || r.Index < 0 || r.Index >= len(profs) {
				return
			}
			pr := probeRes{OK: r.OK, Ms: r.Ms, Proto: r.Proto, How: r.How, Err: r.Err}
			results[r.Index] = pr
			got++
			n, name := got, profs[r.Index].Name
			g.mw.Synchronize(func() {
				g.pv.mu.Lock()
				g.pv.probe[name] = pr
				g.pv.mu.Unlock()
				g.pv.list.Invalidate()
				if progress != nil {
					progress(n, len(profs))
				}
			})
		})
		g.mw.Synchronize(func() {
			g.pingBusy = false
			done(profs, results)
		})
	}()
}

// bestConnect (Home): ping every profile first, then connect to the one with the lowest ping.
func (g *gui) bestConnect() {
	if g.pingBusy {
		return
	}
	if len(g.profiles) == 0 {
		walk.MsgBox(g.mw, appName, "There are no profiles. Import one first.", walk.MsgBoxIconInformation)
		return
	}
	if st := g.snap.State; st != "idle" {
		walk.MsgBox(g.mw, appName, "Disconnect first: Best connect measures every profile, and while the VPN is up the numbers would be wrong.", walk.MsgBoxIconInformation)
		return
	}
	g.bestBtn.set("Testing...", cCard, cMuted)
	g.bestBtn.enabled = false
	g.conn.enabled = false
	g.probeAll(func(profs []*Profile, rs []probeRes) {
		g.bestBtn.enabled = true
		g.conn.enabled = true
		g.bestBtn.set("Best connect", cCard, cOK)
		best := -1
		for i := range profs {
			if rs[i].OK && (best < 0 || rs[i].Ms < rs[best].Ms) {
				best = i
			}
		}
		if best < 0 {
			walk.MsgBox(g.mw, appName, "No profile answers right now.\r\n\r\n"+pingSummary(profs, rs), walk.MsgBoxIconWarning)
			return
		}
		name := profs[best].Name
		g.app.logf("Best connect: %s (%d ms, %s)", name, rs[best].Ms, rs[best].Proto)
		g.reloadProfiles(name) // selects it in the Home list
		go func() {
			if err := g.app.Connect(name); err != nil {
				g.mw.Synchronize(func() { g.refresh() })
			}
		}()
	}, func(n, total int) {
		g.bestBtn.set(fmt.Sprintf("Testing %d/%d", n, total), cCard, cMuted)
	})
}

// pingSummary lists the answers: first the ones that answer (fastest first), then the ones that do not.
func pingSummary(profs []*Profile, rs []probeRes) string {
	type row struct {
		name string
		r    probeRes
	}
	var ok, bad []row
	for i, p := range profs {
		if rs[i].OK {
			ok = append(ok, row{p.Name, rs[i]})
		} else {
			bad = append(bad, row{p.Name, rs[i]})
		}
	}
	sort.Slice(ok, func(i, j int) bool { return ok[i].r.Ms < ok[j].r.Ms })
	var b strings.Builder
	fmt.Fprintf(&b, "%d of %d profiles answer.\r\n", len(ok), len(profs))
	lines := 0
	add := func(s string) {
		if lines == 18 {
			b.WriteString("...\r\n")
		}
		if lines < 18 {
			b.WriteString(s + "\r\n")
		}
		lines++
	}
	for _, x := range ok {
		add(fmt.Sprintf("OK   %d ms   %s  (%s)", x.r.Ms, x.name, x.r.Proto))
	}
	for _, x := range bad {
		why := x.r.Err
		if why == "" {
			why = "no answer"
		}
		add(fmt.Sprintf("NO   %s  (%s): %s", x.name, x.r.Proto, why))
	}
	b.WriteString("\r\nSSH, Snell and VLESS: TCP connect time to the server. WireGuard / AmneziaWG: a real handshake (the server sees this device for a moment). Hysteria 2: a QUIC session with a request through the server. A ping is not a speed test.")
	return b.String()
}
