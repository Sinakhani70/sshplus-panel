package main

import (
	"fmt"
	"runtime"
	"strings"
	"sync"
	"time"

	"github.com/lxn/walk"

	"ckclient/netinfo"
)

// Dashboard (traffic, IP information, website tests) and Unlock pages. All widgets are painted by
// hand with the cached brushes/fonts of ui_windows.go; every network test runs in its own goroutine
// and goes through the tunnel (Outbound.DialTCP).

const (
	histBuckets = 60 // 60 x 10 s = 10 minutes
	bucketSecs  = 10
)

type siteRes struct {
	busy   bool
	ms     int64
	status int
	err    string
	done   bool
}

type dashboard struct {
	g *gui

	mu     sync.Mutex
	ip     *netinfo.IPInfo
	ipErr  string
	ipBusy bool
	showIP bool
	flag   *walk.Bitmap // drawn next to the country (Windows has no flag emoji)
	flagCC string

	sites  map[string]*siteRes
	unlock map[string]*netinfo.UnlockResult
	ubusy  map[string]bool

	// traffic
	upHist, downHist     [histBuckets]float64 // peak bytes/s per 10 s bucket, newest last
	bucketStart          time.Time
	lastUp, lastDown     int64
	lastAt               time.Time
	speedUp, speedDown   float64
	connected            bool
	wasConnected         bool
	trafficW, ipW, siteW *walk.CustomWidget
	unlockW              *walk.CustomWidget
}

var dashSites = []struct{ Name, Host string }{
	{"Apple", "www.apple.com"}, {"GitHub", "github.com"}, {"Google", "www.google.com"}, {"YouTube", "www.youtube.com"},
}

func newDashboard(g *gui) *dashboard {
	return &dashboard{g: g, sites: map[string]*siteRes{}, unlock: map[string]*netinfo.UnlockResult{}, ubusy: map[string]bool{}}
}

func (d *dashboard) px(v int) int { return v * d.g.mw.DPI() / 96 }

// card draws the rounded card background and its title.
func (d *dashboard) card(c *walk.Canvas, w *walk.CustomWidget, title string) walk.Rectangle {
	r := w.ClientBoundsPixels()
	c.FillRectanglePixels(brush(cBG), r)
	rad := walk.Size{Width: d.px(14), Height: d.px(14)}
	c.FillRoundedRectanglePixels(brush(cBorder), r, rad)
	in := walk.Rectangle{X: r.X + 1, Y: r.Y + 1, Width: r.Width - 2, Height: r.Height - 2}
	c.FillRoundedRectanglePixels(brush(cCard), in, rad)
	c.DrawTextPixels(title, font(11, walk.FontBold), cText,
		walk.Rectangle{X: d.px(14), Y: d.px(8), Width: r.Width - d.px(28), Height: d.px(24)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
	return r
}

func (d *dashboard) text(c *walk.Canvas, s string, size int, bold bool, col walk.Color, x, y, w, h int, flags walk.DrawTextFormat) {
	st := walk.FontStyle(0)
	if bold {
		st = walk.FontBold
	}
	c.DrawTextPixels(s, font(size, st), col, walk.Rectangle{X: d.px(x), Y: d.px(y), Width: d.px(w), Height: d.px(h)}, flags|walk.TextSingleLine)
}

// ---------------------------------------------------------------- traffic

// tick runs once a second with the app snapshot: speeds, history, auto IP lookup.
func (d *dashboard) tick(s Snapshot) {
	now := time.Now()
	d.mu.Lock()
	d.connected = s.State == "connected"
	if d.connected && !d.lastAt.IsZero() && s.Up >= d.lastUp && s.Down >= d.lastDown {
		if dt := now.Sub(d.lastAt).Seconds(); dt > 0.2 {
			d.speedUp, d.speedDown = float64(s.Up-d.lastUp)/dt, float64(s.Down-d.lastDown)/dt
		}
	} else {
		d.speedUp, d.speedDown = 0, 0
	}
	d.lastUp, d.lastDown, d.lastAt = s.Up, s.Down, now
	if d.bucketStart.IsZero() || now.Sub(d.bucketStart) >= bucketSecs*time.Second {
		copy(d.upHist[:], d.upHist[1:])
		copy(d.downHist[:], d.downHist[1:])
		d.upHist[histBuckets-1], d.downHist[histBuckets-1] = 0, 0
		d.bucketStart = now
	}
	if d.speedUp > d.upHist[histBuckets-1] {
		d.upHist[histBuckets-1] = d.speedUp
	}
	if d.speedDown > d.downHist[histBuckets-1] {
		d.downHist[histBuckets-1] = d.speedDown
	}
	startIP := d.connected && !d.wasConnected
	d.wasConnected = d.connected
	if !d.connected {
		d.ip, d.ipErr = nil, ""
	}
	d.mu.Unlock()
	if startIP {
		go func() { time.Sleep(2 * time.Second); d.refreshIP() }()
	}
	if d.g.cur == 1 {
		d.trafficW.Invalidate()
		d.ipW.Invalidate()
		d.siteW.Invalidate()
	} else if d.g.cur == 3 {
		d.unlockW.Invalidate()
	}
}

func (d *dashboard) paintTraffic(c *walk.Canvas, _ walk.Rectangle) error {
	r := d.card(c, d.trafficW, "Traffic Stats")
	d.mu.Lock()
	defer d.mu.Unlock()
	w := r.Width
	// 10-minute graph: peak speed per 10 s, download (cyan) behind upload (orange)
	gx, gy, gw := d.px(14), d.px(38), w-d.px(28)
	gh := max(r.Height-d.px(38)-d.px(112), d.px(44)) // the graph takes the height the layout gives the card
	c.FillRoundedRectanglePixels(brush(cInput), walk.Rectangle{X: gx, Y: gy, Width: gw, Height: gh}, walk.Size{Width: d.px(8), Height: d.px(8)})
	peak := 1024.0
	for i := 0; i < histBuckets; i++ {
		peak = max(peak, d.upHist[i], d.downHist[i])
	}
	bw := gw / histBuckets
	for i := 0; i < histBuckets; i++ {
		bar := func(v float64, col walk.Color, inset int) {
			h := int(v / peak * float64(gh-d.px(6)))
			if v > 0 && h < d.px(2) {
				h = d.px(2)
			}
			if h > 0 {
				c.FillRectanglePixels(brush(col), walk.Rectangle{X: gx + i*bw + inset, Y: gy + gh - d.px(3) - h, Width: bw - 2*inset - 1, Height: h})
			}
		}
		bar(d.downHist[i], cPrim, 0)
		bar(d.upHist[i], cWarn, d.px(1)+bw/4)
	}
	d.text(c, "10 min  ·  peak "+fmtBytes(int64(peak))+"/s", 8, false, cMuted, 22, 40, 250, 16, walk.TextLeft)
	// numbers
	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)
	cell := func(i int, label, val string, col walk.Color) {
		cx := 14 + (i%3)*140
		cy := (gy+gh)*96/d.g.mw.DPI() + 10 + (i/3)*46
		d.text(c, label, 8, false, cMuted, cx, cy, 130, 16, walk.TextLeft)
		d.text(c, val, 11, true, col, cx, cy+16, 130, 22, walk.TextLeft)
	}
	cell(0, "Upload speed", fmtBytes(int64(d.speedUp))+"/s", cWarn)
	cell(1, "Download speed", fmtBytes(int64(d.speedDown))+"/s", cPrim)
	cell(2, "Active connections", fmt.Sprint(activeTCP.Load()), cOK)
	cell(3, "Uploaded", fmtBytes(d.lastUp), cText)
	cell(4, "Downloaded", fmtBytes(d.lastDown), cText)
	cell(5, "Memory", fmtBytes(int64(ms.Sys)), cText)
	return nil
}

// ---------------------------------------------------------------- IP information

func (d *dashboard) dial() netinfo.DialFn {
	d.g.app.mu.Lock()
	t := d.g.app.tunnel
	d.g.app.mu.Unlock()
	if t == nil || !t.Connected() {
		return nil
	}
	return t.DialTCP
}

func (d *dashboard) refreshIP() {
	defer recoverLog()
	dial := d.dial()
	d.mu.Lock()
	if d.ipBusy {
		d.mu.Unlock()
		return
	}
	if dial == nil {
		d.ip, d.ipErr = nil, "Connect first"
		d.mu.Unlock()
		return
	}
	d.ipBusy, d.ipErr = true, ""
	d.mu.Unlock()
	ip, err := netinfo.FetchIPInfo(dial)
	d.mu.Lock()
	d.ipBusy = false
	if err != nil {
		d.ip, d.ipErr = nil, err.Error()
	} else {
		d.ip = &ip
	}
	cc := ""
	if d.ip != nil {
		cc = d.ip.CC
	}
	d.mu.Unlock()
	d.g.mw.Synchronize(func() { d.ipW.Invalidate() })
	if cc != "" && cc != d.flagCC {
		if img, err := netinfo.FetchFlag(dial, cc, true); err == nil {
			d.g.mw.Synchronize(func() {
				bm, err := walk.NewBitmapFromImageForDPI(img, 96)
				if err != nil {
					return
				}
				d.mu.Lock()
				old := d.flag
				d.flag, d.flagCC = bm, cc
				d.mu.Unlock()
				if old != nil {
					old.Dispose()
				}
				d.ipW.Invalidate()
			})
		}
	}
}

func (d *dashboard) paintIP(c *walk.Canvas, _ walk.Rectangle) error {
	r := d.card(c, d.ipW, "IP Information")
	d.mu.Lock()
	defer d.mu.Unlock()
	c.DrawTextPixels("Refresh", font(9, walk.FontBold), cPrim,
		walk.Rectangle{X: r.Width - d.px(90), Y: d.px(8), Width: d.px(76), Height: d.px(24)}, walk.TextRight|walk.TextVCenter|walk.TextSingleLine)
	switch {
	case d.ipBusy:
		d.text(c, "Looking up the exit address...", 9, false, cMuted, 14, 44, 400, 20, walk.TextLeft)
	case d.ip == nil:
		msg := d.ipErr
		if msg == "" {
			msg = "Connect, then press Refresh"
		}
		d.text(c, msg, 9, false, cMuted, 14, 44, 400, 40, walk.TextLeft)
	default:
		ip := d.ip
		// flag (or the country code in a badge) + country name
		fr := walk.Rectangle{X: d.px(14), Y: d.px(38), Width: d.px(36), Height: d.px(24)}
		if d.flag != nil && d.flagCC == ip.CC {
			c.DrawImageStretchedPixels(d.flag, fr)
		} else {
			c.FillRoundedRectanglePixels(brush(cInput), fr, walk.Size{Width: d.px(5), Height: d.px(5)})
			c.DrawTextPixels(ip.CC, font(9, walk.FontBold), cMuted, fr, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
		}
		d.text(c, ip.Country, 11, true, cText, 58, 38, 360, 24, walk.TextLeft|walk.TextVCenter)
		addr := "••••••••••  (show)"
		if d.showIP {
			addr = ip.IP + "  (hide)"
		}
		rows := [][2]string{
			{"IP", addr},
			{"ISP", ip.ISP},
			{"ASN", ip.AS},
			{"Location", strings.Trim(ip.City+", "+ip.Region, ", ")},
			{"Timezone", ip.TZ},
		}
		for i, row := range rows {
			y := 70 + i*15
			d.text(c, row[0], 8, false, cMuted, 14, y, 70, 14, walk.TextLeft)
			col := cText
			if i == 0 {
				col = cPrim
			}
			d.text(c, row[1], 9, i == 0, col, 84, y-1, 340, 14, walk.TextLeft|walk.TextEndEllipsis)
		}
	}
	return nil
}

func (d *dashboard) ipMouse(x, y int, b walk.MouseButton) {
	if b != walk.LeftButton {
		return
	}
	w := d.ipW.ClientBoundsPixels().Width
	switch {
	case x > w-d.px(100) && y < d.px(34):
		go d.refreshIP()
	case y >= d.px(70) && y < d.px(85): // the address row toggles masking
		d.mu.Lock()
		d.showIP = !d.showIP
		d.mu.Unlock()
		d.ipW.Invalidate()
	}
}

// ---------------------------------------------------------------- website tests

func (d *dashboard) testSite(host string) {
	defer recoverLog()
	dial := d.dial()
	d.mu.Lock()
	r := d.sites[host]
	if r == nil {
		r = &siteRes{}
		d.sites[host] = r
	}
	if r.busy {
		d.mu.Unlock()
		return
	}
	if dial == nil {
		*r = siteRes{done: true, err: "connect first"}
		d.mu.Unlock()
		d.g.mw.Synchronize(func() { d.siteW.Invalidate() })
		return
	}
	*r = siteRes{busy: true}
	d.mu.Unlock()
	ms, st, err := netinfo.SiteTest(dial, host)
	d.mu.Lock()
	*r = siteRes{done: true, ms: ms, status: st}
	if err != nil {
		r.err = "failed"
	}
	d.mu.Unlock()
	d.g.mw.Synchronize(func() { d.siteW.Invalidate() })
}

func (d *dashboard) paintSites(c *walk.Canvas, _ walk.Rectangle) error {
	r := d.card(c, d.siteW, "Website Tests")
	c.DrawTextPixels("Test all", font(9, walk.FontBold), cPrim,
		walk.Rectangle{X: r.Width - d.px(90), Y: d.px(8), Width: d.px(76), Height: d.px(24)}, walk.TextRight|walk.TextVCenter|walk.TextSingleLine)
	d.mu.Lock()
	defer d.mu.Unlock()
	tw := (r.Width - d.px(28) - 3*d.px(8)) / 4
	for i, s := range dashSites {
		x := d.px(14) + i*(tw+d.px(8))
		y := d.px(40)
		th := max(r.Height-y-d.px(14), d.px(64))
		mid := (th - d.px(46)) / 2
		c.FillRoundedRectanglePixels(brush(cInput), walk.Rectangle{X: x, Y: y, Width: tw, Height: th}, walk.Size{Width: d.px(10), Height: d.px(10)})
		c.DrawTextPixels(s.Name, font(10, walk.FontBold), cText, walk.Rectangle{X: x, Y: y + mid + d.px(2), Width: tw, Height: d.px(22)}, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
		label, col := "Test", cPrim
		if res := d.sites[s.Host]; res != nil {
			switch {
			case res.busy:
				label, col = "...", cMuted
			case res.err != "":
				label, col = res.err, cErr
			case res.done && res.status >= 400:
				label, col = fmt.Sprintf("HTTP %d · %d ms", res.status, res.ms), cWarn
			case res.done:
				label, col = fmt.Sprintf("%d ms", res.ms), cOK
			}
		}
		c.DrawTextPixels(label, font(9, walk.FontBold), col, walk.Rectangle{X: x, Y: y + mid + d.px(30), Width: tw, Height: d.px(22)}, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
	}
	return nil
}

func (d *dashboard) siteMouse(x, y int, b walk.MouseButton) {
	if b != walk.LeftButton {
		return
	}
	w := d.siteW.ClientBoundsPixels().Width
	if y < d.px(34) && x > w-d.px(100) {
		for _, s := range dashSites {
			go d.testSite(s.Host)
		}
		return
	}
	tw := (w - d.px(28) - 3*d.px(8)) / 4
	for i, s := range dashSites {
		x0 := d.px(14) + i*(tw+d.px(8))
		if x >= x0 && x < x0+tw && y >= d.px(40) {
			go d.testSite(s.Host)
		}
	}
}

// ---------------------------------------------------------------- unlock

func (d *dashboard) testUnlock(s netinfo.UnlockService) {
	defer recoverLog()
	dial := d.dial()
	d.mu.Lock()
	if d.ubusy[s.Name] {
		d.mu.Unlock()
		return
	}
	if dial == nil {
		d.unlock[s.Name] = &netinfo.UnlockResult{State: "failed", Note: "connect first"}
		d.mu.Unlock()
		d.g.mw.Synchronize(func() { d.unlockW.Invalidate() })
		return
	}
	d.ubusy[s.Name] = true
	d.mu.Unlock()
	res := netinfo.CheckUnlock(dial, s)
	d.mu.Lock()
	d.ubusy[s.Name] = false
	d.unlock[s.Name] = &res
	d.mu.Unlock()
	d.g.mw.Synchronize(func() { d.unlockW.Invalidate() })
}

func (d *dashboard) testAllUnlock() {
	for _, s := range netinfo.UnlockServices {
		go d.testUnlock(s)
	}
}

const unlockRowH = 52 // minimum; rows grow to fill the page

func (d *dashboard) unlockRow(h int) int {
	n := (len(netinfo.UnlockServices) + 1) / 2
	return max((h-(n-1)*d.px(8))/n, d.px(unlockRowH))
}

func (d *dashboard) paintUnlock(c *walk.Canvas, _ walk.Rectangle) error {
	r := d.unlockW.ClientBoundsPixels()
	c.FillRectanglePixels(brush(cBG), r)
	d.mu.Lock()
	defer d.mu.Unlock()
	tw := (r.Width - d.px(8)) / 2
	for i, s := range netinfo.UnlockServices {
		x := (i % 2) * (tw + d.px(8))
		rh := d.unlockRow(r.Height)
		y := (i / 2) * (rh + d.px(8))
		box := walk.Rectangle{X: x, Y: y, Width: tw, Height: rh}
		c.FillRoundedRectanglePixels(brush(cBorder), box, walk.Size{Width: d.px(12), Height: d.px(12)})
		c.FillRoundedRectanglePixels(brush(cCard), walk.Rectangle{X: x + 1, Y: y + 1, Width: tw - 2, Height: rh - 2}, walk.Size{Width: d.px(12), Height: d.px(12)})
		c.DrawTextPixels(s.Name, font(10, walk.FontBold), cText, walk.Rectangle{X: x + d.px(12), Y: y + rh/2 - d.px(22), Width: tw - d.px(24), Height: d.px(20)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
		label, col, note := "Tap to test", cMuted, ""
		if d.ubusy[s.Name] {
			label, col = "Testing...", cMuted
		} else if res := d.unlock[s.Name]; res != nil {
			switch res.State {
			case "ok":
				label, col = "Reachable", cOK
			case "blocked":
				label, col = "Blocked", cErr
			default:
				label, col = "Failed", cWarn
			}
			note = res.Note
			if res.Ms > 0 {
				note += fmt.Sprintf(" · %d ms", res.Ms)
			}
		}
		c.DrawTextPixels(label, font(9, walk.FontBold), col, walk.Rectangle{X: x + d.px(12), Y: y + rh/2 + d.px(2), Width: tw/2 - d.px(12), Height: d.px(18)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
		c.DrawTextPixels(note, font(8, 0), cMuted, walk.Rectangle{X: x + tw/2, Y: y + rh/2 + d.px(2), Width: tw/2 - d.px(10), Height: d.px(18)}, walk.TextRight|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	}
	return nil
}

func (d *dashboard) unlockMouse(x, y int, b walk.MouseButton) {
	if b != walk.LeftButton {
		return
	}
	w := d.unlockW.ClientBoundsPixels().Width
	tw := (w - d.px(8)) / 2
	col := 0
	if x >= tw+d.px(8) {
		col = 1
	}
	row := y / (d.unlockRow(d.unlockW.ClientBoundsPixels().Height) + d.px(8))
	if i := row*2 + col; i >= 0 && i < len(netinfo.UnlockServices) {
		go d.testUnlock(netinfo.UnlockServices[i])
	}
}
