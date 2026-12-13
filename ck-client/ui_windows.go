//go:build windows

package main

import (
	"bytes"
	_ "embed"
	"fmt"
	"image"
	_ "image/png"
	"io"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/lxn/walk"

	"ckclient/awg"
	"ckclient/vless"
	"github.com/lxn/win"
	"golang.org/x/sys/windows"
)

//go:embed assets/logo.png
var logoPNG []byte

// Palette taken from the CK.VPN web panel.
var (
	cBG     = walk.RGB(0x0b, 0x11, 0x20)
	cCard   = walk.RGB(0x11, 0x18, 0x27)
	cBorder = walk.RGB(0x1f, 0x29, 0x37)
	cInput  = walk.RGB(0x08, 0x0c, 0x17)
	cText   = walk.RGB(0xf3, 0xf4, 0xf6)
	cMuted  = walk.RGB(0x9c, 0xa3, 0xaf)
	cPrim   = walk.RGB(0x06, 0xb6, 0xd4)
	cPrimDk = walk.RGB(0x03, 0x11, 0x16)
	cOK     = walk.RGB(0x10, 0xb9, 0x81)
	cErr    = walk.RGB(0xef, 0x44, 0x44)
	cWarn   = walk.RGB(0xf5, 0x9e, 0x0b)
)

var (
	uxtheme       = windows.NewLazySystemDLL("uxtheme.dll")
	pSetWinTheme  = uxtheme.NewProc("SetWindowTheme")
	dwmapi        = windows.NewLazySystemDLL("dwmapi.dll")
	pDwmSetWinAtt = dwmapi.NewProc("DwmSetWindowAttribute")
)

// darkControl asks Windows 10/11 to draw a native control with its dark theme.
func darkControl(w walk.Window, class string) {
	c, _ := syscall.UTF16PtrFromString(class)
	pSetWinTheme.Call(uintptr(w.Handle()), uintptr(unsafe.Pointer(c)), 0)
}

func darkTitleBar(w walk.Window) {
	v := int32(1)
	pDwmSetWinAtt.Call(uintptr(w.Handle()), 20, uintptr(unsafe.Pointer(&v)), 4) // DWMWA_USE_IMMERSIVE_DARK_MODE
}

// Brushes and fonts are cached: the status card repaints every second, and creating new GDI
// objects on each paint (and never freeing them) exhausted Windows' 10,000-object limit after a few minutes.
var (
	cacheMu sync.Mutex
	brushes = map[walk.Color]walk.Brush{}
	fonts   = map[[2]int]*walk.Font{}
)

func brush(c walk.Color) walk.Brush {
	cacheMu.Lock()
	defer cacheMu.Unlock()
	if b, ok := brushes[c]; ok {
		return b
	}
	b, _ := walk.NewSolidColorBrush(c)
	brushes[c] = b
	return b
}

func font(size int, style walk.FontStyle) *walk.Font {
	cacheMu.Lock()
	defer cacheMu.Unlock()
	k := [2]int{size, int(style)}
	if f, ok := fonts[k]; ok {
		return f
	}
	f, _ := walk.NewFont("Segoe UI", size, style)
	fonts[k] = f
	return f
}

var pGetGuiResources = windows.NewLazySystemDLL("user32.dll").NewProc("GetGuiResources")

// gdiObjects returns this process' GDI object count (limit 10,000) for the log.
func gdiObjects() int {
	h, _ := windows.GetCurrentProcess()
	n, _, _ := pGetGuiResources.Call(uintptr(h), 0) // GR_GDIOBJECTS
	return int(n)
}

func fmtBytes(n int64) string {
	u := []string{"B", "KB", "MB", "GB", "TB"}
	f, i := float64(n), 0
	for f >= 1024 && i < 4 {
		f /= 1024
		i++
	}
	if i == 0 {
		return fmt.Sprintf("%d B", n)
	}
	return fmt.Sprintf("%.1f %s", f, u[i])
}

// ---------------------------------------------------------------- flat button

type flatButton struct {
	*walk.CustomWidget
	text    string
	bg, fg  walk.Color
	enabled bool
	down    bool
	onClick func()
	fnt     *walk.Font
	left    bool // left-aligned label (navigation entries)
}

func newFlatButton(parent walk.Container, text string, bg, fg walk.Color, fnt *walk.Font, onClick func()) *flatButton {
	b := &flatButton{text: text, bg: bg, fg: fg, enabled: true, onClick: onClick, fnt: fnt}
	cw, _ := walk.NewCustomWidgetPixels(parent, 0, b.paint)
	cw.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	b.CustomWidget = cw
	cw.SetCursor(walk.CursorHand())
	cw.MouseDown().Attach(func(x, y int, btn walk.MouseButton) {
		if btn == walk.LeftButton && b.enabled {
			b.down = true
			cw.Invalidate()
		}
	})
	cw.MouseUp().Attach(func(x, y int, btn walk.MouseButton) {
		was := b.down
		b.down = false
		cw.Invalidate()
		bd := cw.BoundsPixels()
		if was && b.enabled && x >= 0 && y >= 0 && x < bd.Width && y < bd.Height && b.onClick != nil {
			b.onClick()
		}
	})
	return b
}

func (b *flatButton) set(text string, bg, fg walk.Color) {
	b.text, b.bg, b.fg = text, bg, fg
	b.Invalidate()
}

func (b *flatButton) paint(c *walk.Canvas, _ walk.Rectangle) error {
	r := b.ClientBoundsPixels()
	backdropFill(c, b.CustomWidget, r)
	fg := b.fg
	if !b.enabled {
		fg = cMuted
	}
	rad := r.Height / 3
	body := r
	if b.down { // pressed: a pixel smaller
		body = walk.Rectangle{X: r.X + 1, Y: r.Y + 1, Width: r.Width - 2, Height: r.Height - 2}
	}
	var pill *walk.Bitmap
	switch b.bg {
	case cPrim:
		pill = pillBitmap(body.Width, body.Height, cPrim, walk.RGB(0x8b, 0x5c, 0xf6))
	case cErr:
		pill = pillBitmap(body.Width, body.Height, cErr, walk.RGB(0xec, 0x48, 0x99))
	}
	if pill != nil && b.enabled {
		c.DrawBitmapWithOpacityPixels(pill, body, 255)
	} else if b.bg == cPrim || b.bg == cErr { // disabled primary
		c.FillRoundedRectanglePixels(brush(walk.RGB(0x1f, 0x29, 0x37)), body, walk.Size{Width: rad, Height: rad})
	} else {
		drawGlassTint(c, body, rad, cyanTint)
	}
	if b.left {
		tr := walk.Rectangle{X: r.X + 14, Y: r.Y, Width: r.Width - 14, Height: r.Height}
		return c.DrawTextPixels(b.text, b.fnt, fg, tr, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
	}
	return c.DrawTextPixels(b.text, b.fnt, fg, r, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
}

// ---------------------------------------------------------------- main window

type gui struct {
	app    *App
	mw     *walk.MainWindow
	hero   *walk.CustomWidget
	conn   *flatButton
	cmb    *walk.ComboBox
	pv     *profilesView
	pvConn *flatButton
	bd     backdropState
	pages  []*walk.Composite
	navw   *navBar
	cur    int
	dash   *dashboard
	logs   *walk.TextEdit
	ni     *walk.NotifyIcon

	logo     *walk.Bitmap
	snap     Snapshot
	logCount int
	profiles []*Profile
	pingBtn  *flatButton // "Ping all"
	selBtn   *flatButton // "Select" / "Done"
	bestBtn  *flatButton // "Best connect" (Home)
	selDel   *flatButton // "Delete (N)" of the select mode
	selRow   *walk.ContainerBase
	pingBusy bool
	quitting bool
}

func runUI(app *App, connect string) {
	// single instance
	mtx, _ := windows.UTF16PtrFromString("Local\\CKClientSingleInstance")
	if h, err := windows.CreateMutex(nil, false, mtx); err == windows.ERROR_ALREADY_EXISTS {
		windows.CloseHandle(h)
		walk.MsgBox(nil, appName, "CK Client is already running (check the system tray).", walk.MsgBoxIconInformation)
		return
	}

	g := &gui{app: app}
	theGUI = g
	if err := g.build(); err != nil {
		walk.MsgBox(nil, appName, "UI error: "+err.Error(), walk.MsgBoxIconError)
		return
	}
	if connect != "" {
		go app.Connect(connect)
	}
	// refresh loop
	go func() {
		n := 0
		for range time.Tick(time.Second) {
			g.mw.Synchronize(g.refresh)
			if n++; n%300 == 0 { // every 5 minutes: a rising number would show a resource leak
				app.logf("GDI objects in use: %d / 10000", gdiObjects())
			}
		}
	}()
	g.mw.Run()
	app.Disconnect()
	g.ni.Dispose()
}

func (g *gui) build() error {
	mw, err := walk.NewMainWindow()
	if err != nil {
		return err
	}
	g.mw = mw
	mw.SetTitle(appName)
	mw.SetBackground(brush(cBG))
	mw.SetLayout(walk.NewVBoxLayout())
	l := mw.Layout().(*walk.BoxLayout)
	l.SetMargins(walk.Margins{HNear: 0, VNear: 0, HFar: 0, VFar: 0})
	l.SetSpacing(0)

	if img, _, err := image.Decode(bytes.NewReader(logoPNG)); err == nil {
		g.logo, _ = walk.NewBitmapFromImageForDPI(img, 96)
		if ic, err := walk.NewIconFromImageForDPI(img, 96); err == nil {
			mw.SetIcon(ic)
			if ni, err := walk.NewNotifyIcon(mw); err == nil {
				g.ni = ni
				ni.SetIcon(ic)
				ni.SetToolTip(appName)
				ni.SetVisible(true)
			}
		}
	}

	// ---- layout: sidebar (navigation) + pages, in the style of Clash Verge
	shell, _ := walk.NewComposite(mw)
	shell.SetBackground(brush(cBG))
	g.bdReg(shell)
	sl := walk.NewHBoxLayout()
	sl.SetMargins(walk.Margins{})
	sl.SetSpacing(0)
	shell.SetLayout(sl)

	side, _ := walk.NewComposite(shell)
	side.SetBackground(brush(cBG))
	g.bdReg(side)
	sdl := walk.NewVBoxLayout()
	sdl.SetMargins(walk.Margins{HNear: 10, VNear: 14, HFar: 6, VFar: 10})
	sdl.SetSpacing(6)
	side.SetLayout(sdl)
	side.SetMinMaxSize(walk.Size{Width: 150}, walk.Size{Width: 150})

	content, _ := walk.NewComposite(shell)
	content.SetBackground(brush(cBG))
	g.bdReg(content)
	cl := walk.NewVBoxLayout()
	cl.SetMargins(walk.Margins{})
	cl.SetSpacing(0)
	content.SetLayout(cl)

	newPage := func() *walk.Composite {
		p, _ := walk.NewComposite(content)
		p.SetBackground(brush(cBG))
		g.bdReg(p)
		pl := walk.NewVBoxLayout()
		pl.SetMargins(walk.Margins{HNear: 8, VNear: 0, HFar: 16, VFar: 14})
		pl.SetSpacing(10)
		p.SetLayout(pl)
		g.pages = append(g.pages, p)
		return p
	}
	pageHome, pageDash, pageProfiles, pageUnlock, pageLogs, pageSettings := newPage(), newPage(), newPage(), newPage(), newPage(), newPage()
	var brand *walk.CustomWidget
	brand, _ = walk.NewCustomWidgetPixels(side, 0, func(c *walk.Canvas, _ walk.Rectangle) error {
		dpi := g.mw.DPI()
		px := func(v int) int { return v * dpi / 96 }
		r := walk.Rectangle{X: 0, Y: 0, Width: px(134), Height: px(44)}
		backdropFill(c, brand, r)
		if g.logo != nil {
			c.DrawBitmapWithOpacityPixels(g.logo, walk.Rectangle{X: px(8), Y: px(6), Width: px(32), Height: px(32)}, 255)
		}
		return c.DrawTextPixels(appName, font(11, walk.FontBold), cText,
			walk.Rectangle{X: px(48), Y: 0, Width: px(86), Height: px(44)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
	})
	brand.SetPaintMode(walk.PaintBuffered)
	brand.SetMinMaxSize(walk.Size{Height: 44}, walk.Size{Height: 44})
	g.navw = newNavBar(side, g, []string{"\u2302   Home", "\u25a6   Dashboard", "\u21c4   Profiles", "\u2605   Unlock", "\u2630   Logs", "\u2699   Settings"}, func(i int) { g.showPage(i) })
	walk.NewVSpacer(side)

	// ---- Home: status card, connect button, quick profile switch
	g.hero, _ = walk.NewCustomWidgetPixels(pageHome, 0, g.paintHero)
	g.hero.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	g.hero.SetMinMaxSize(walk.Size{Width: 380, Height: 250}, walk.Size{Height: 250})
	g.conn = newFlatButton(pageHome, "Connect", cPrim, cPrimDk, font(12, walk.FontBold), g.toggle)
	g.conn.SetMinMaxSize(walk.Size{Height: 50}, walk.Size{Height: 50})
	g.bestBtn = newFlatButton(pageHome, "Best connect", cCard, cOK, font(10, walk.FontBold), g.bestConnect)
	g.bestBtn.SetMinMaxSize(walk.Size{Height: 38}, walk.Size{Height: 38})
	hl, _ := walk.NewLabel(pageHome)
	hl.SetText("Profile")
	hl.SetTextColor(cMuted)
	hl.SetFont(font(9, walk.FontBold))
	g.cmb, _ = walk.NewComboBox(pageHome)
	g.cmb.SetFont(font(10, 0))
	darkControl(g.cmb, "DarkMode_CFD")
	g.cmb.CurrentIndexChanged().Attach(func() {
		if g.pv != nil {
			g.pv.sync()
		}
	})
	walk.NewVSpacer(pageHome)

	// ---- Dashboard: traffic, IP information, website tests
	g.dash = newDashboard(g)
	dsh := g.dash
	dsh.trafficW, _ = walk.NewCustomWidgetPixels(pageDash, 0, dsh.paintTraffic)
	dsh.trafficW.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	dsh.trafficW.SetMinMaxSize(walk.Size{Width: 380, Height: 212}, walk.Size{Height: 212})
	dsh.ipW, _ = walk.NewCustomWidgetPixels(pageDash, 0, dsh.paintIP)
	dsh.ipW.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	dsh.ipW.SetMinMaxSize(walk.Size{Width: 380, Height: 156}, walk.Size{Height: 156})
	dsh.ipW.MouseDown().Attach(dsh.ipMouse)
	dsh.siteW, _ = walk.NewCustomWidgetPixels(pageDash, 0, dsh.paintSites)
	dsh.siteW.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	dsh.siteW.SetMinMaxSize(walk.Size{Width: 380, Height: 118}, walk.Size{Height: 118})
	walk.NewVSpacer(pageDash) // content stays compact at the top
	dsh.siteW.MouseDown().Attach(dsh.siteMouse)

	// ---- Unlock: reachability of streaming / AI services through the tunnel
	ut, _ := walk.NewLabel(pageUnlock)
	ut.SetText("Unlock Test - can the service be reached through the tunnel? (tap a card to test one)")
	ut.SetTextColor(cMuted)
	ut.SetFont(font(8, 0))
	ua := newFlatButton(pageUnlock, "Test all", cPrim, cPrimDk, font(9, walk.FontBold), dsh.testAllUnlock)
	ua.SetMinMaxSize(walk.Size{Height: 32}, walk.Size{Height: 32})
	dsh.unlockW, _ = walk.NewCustomWidgetPixels(pageUnlock, 0, dsh.paintUnlock)
	dsh.unlockW.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	dsh.unlockW.SetMinMaxSize(walk.Size{Width: 380, Height: 300}, walk.Size{Height: 300})
	walk.NewVSpacer(pageUnlock)
	dsh.unlockW.MouseDown().Attach(dsh.unlockMouse)

	// ---- Profiles: cover-flow of the profiles, toolbar above, actions below
	small := font(9, walk.FontBold)
	toolbar := func(parent walk.Container, spacerFirst bool, items []struct {
		t  string
		bg walk.Color
		fg walk.Color
		w  int
		fn func()
	}) (bs []*flatButton) {
		row, _ := walk.NewComposite(parent)
		row.SetBackground(brush(cBG))
		g.bdReg(row)
		rl := walk.NewHBoxLayout()
		rl.SetMargins(walk.Margins{})
		rl.SetSpacing(8)
		row.SetLayout(rl)
		row.SetMinMaxSize(walk.Size{Height: 36}, walk.Size{Height: 36})
		if spacerFirst {
			walk.NewHSpacer(row)
		}
		for _, b := range items {
			fb := newFlatButton(row, b.t, b.bg, b.fg, small, b.fn)
			fb.SetMinMaxSize(walk.Size{Width: b.w, Height: 32}, walk.Size{Width: b.w, Height: 32})
			bs = append(bs, fb)
		}
		walk.NewHSpacer(row)
		return bs
	}
	type btn = struct {
		t  string
		bg walk.Color
		fg walk.Color
		w  int
		fn func()
	}
	profBar := toolbar(pageProfiles, false, []btn{
		{"Import", cPrim, cPrimDk, 84, g.importClipboard},
		{"QR", cCard, cPrim, 56, g.scanQR},
		{"File...", cCard, cPrim, 76, g.importFile},
		{"New", cCard, cText, 64, func() { g.edit(nil) }},
		{"Ping all", cCard, cOK, 84, g.pingAll},
		{"Select", cCard, cText, 70, g.toggleSelect},
	})
	g.selBtn = profBar[len(profBar)-1]
	g.pingBtn = profBar[len(profBar)-2]
	// the bar of the select mode (hidden until "Select")
	selBar := toolbar(pageProfiles, false, []btn{
		{"Select all", cCard, cPrim, 92, g.selectAll},
		{"Deselect all", cCard, cPrim, 100, g.selectNone},
		{"Delete", cCard, cErr, 110, g.deleteChecked},
	})
	g.selDel = selBar[2]
	g.selRow = selBar[0].Parent().AsContainerBase()
	g.selRow.SetVisible(false)
	g.pv = newProfilesView(pageProfiles, g)
	pvBtns := toolbar(g.pv.right, true, []btn{
		{"Connect", cPrim, cPrimDk, 96, g.toggle},
		{"Edit", cCard, cText, 72, func() { g.edit(g.selected()) }},
		{"Delete", cCard, cErr, 72, g.deleteSelected},
	})
	g.pvConn = pvBtns[0]
	g.reloadProfiles("")

	// ---- Logs
	g.logs, _ = walk.NewTextEdit(pageLogs)
	g.logs.SetReadOnly(true)
	g.logs.SetBackground(brush(cInput))
	g.logs.SetTextColor(cMuted)
	g.logs.SetFont(font(8, 0))
	darkControl(g.logs, "DarkMode_Explorer")
	lrow, _ := walk.NewComposite(pageLogs)
	lrow.SetBackground(brush(cBG))
	g.bdReg(lrow)
	lrl := walk.NewHBoxLayout()
	lrl.SetMargins(walk.Margins{})
	lrl.SetSpacing(8)
	lrow.SetLayout(lrl)
	cp := newFlatButton(lrow, "Copy log", cCard, cPrim, small, func() { _ = walk.Clipboard().SetText(g.logs.Text()) })
	cp.SetMinMaxSize(walk.Size{Width: 90, Height: 30}, walk.Size{Width: 90, Height: 30})

	// ---- Settings / About
	for _, line := range []struct {
		t    string
		bold bool
	}{
		{appName, true},
		{"Version " + appVersion, false},
		{"SSH + UDPGW and Snell v1-v5 tunnel client", false},
		{"Snell v4/v5 uses the mihomo core (GPL-3.0); CK Client is GPL-3.0.", false},
		{"Settings per profile (mode, DNS, UDPGW, TLS) are in the profile editor: Profiles > Edit.", false},
		{"Data folder: " + configDir(), false},
	} {
		l, _ := walk.NewLabel(pageSettings)
		l.SetText(line.t)
		l.SetTextColor(cText)
		if line.bold {
			l.SetFont(font(13, walk.FontBold))
		} else {
			l.SetTextColor(cMuted)
			l.SetFont(font(9, 0))
		}
	}
	of := newFlatButton(pageSettings, "Open data folder", cCard, cPrim, small, func() {
		_ = exec.Command("explorer", configDir()).Start()
	})
	of.SetMinMaxSize(walk.Size{Width: 140, Height: 30}, walk.Size{Width: 140, Height: 30})
	walk.NewVSpacer(pageSettings)
	g.showPage(0)

	mw.SetMinMaxSize(walk.Size{Width: 640, Height: 560}, walk.Size{})
	mw.SetSize(walk.Size{Width: 646, Height: 580})
	hw := mw.Handle()
	st := win.GetWindowLong(hw, win.GWL_STYLE)
	win.SetWindowLong(hw, win.GWL_STYLE, st|win.WS_MAXIMIZEBOX|win.WS_THICKFRAME)
	darkTitleBar(mw)

	// close = hide to tray while connected, otherwise quit
	mw.Closing().Attach(func(cancel *bool, _ walk.CloseReason) {
		if g.quitting || g.snap.State == "idle" || g.snap.State == "error" || g.ni == nil {
			return
		}
		*cancel = true
		mw.Hide()
		g.ni.ShowInfo(appName, "Still running in the tray. Right-click the icon to exit.")
	})

	if g.ni != nil {
		g.ni.MouseDown().Attach(func(x, y int, b walk.MouseButton) {
			if b == walk.LeftButton {
				mw.Show()
				win.SetForegroundWindow(mw.Handle())
			}
		})
		add := func(text string, fn func()) {
			a := walk.NewAction()
			a.SetText(text)
			a.Triggered().Attach(fn)
			g.ni.ContextMenu().Actions().Add(a)
		}
		add("Show", func() { mw.Show(); win.SetForegroundWindow(mw.Handle()) })
		add("Connect / Disconnect", g.toggle)
		add("Exit", func() { g.quitting = true; mw.Close() })
	}

	mw.Show()
	g.refreshBackdrop()
	mw.SizeChanged().Attach(g.scheduleBackdrop)
	g.refresh()
	return nil
}

func (g *gui) selected() *Profile {
	i := g.cmb.CurrentIndex()
	if i < 0 || i >= len(g.profiles) {
		return nil
	}
	return g.profiles[i]
}

func (g *gui) reloadProfiles(sel string) {
	if g.pv != nil {
		defer g.pv.invalidate()
	}
	g.profiles = g.app.store.List()
	names := make([]string, len(g.profiles))
	idx := 0
	for i, p := range g.profiles {
		names[i] = p.Name + "   ·   " + profileTag(p)
		if p.Name == sel {
			idx = i
		}
	}
	g.cmb.SetModel(names)
	if len(names) > 0 {
		g.cmb.SetCurrentIndex(idx)
		if g.pv != nil {
			g.pv.sync()
		}
	}
}

// showPage switches the visible page and highlights its navigation entry.
func (g *gui) showPage(i int) {
	g.cur = i
	for k, p := range g.pages {
		p.SetVisible(k == i)
	}
	if g.navw != nil {
		g.navw.setSel(i)
	}
}

// importClipboard creates profiles from a link copied in the CK.VPN panel
// (ssh:// link, list of links, or the subscription URL).
func (g *gui) importClipboard() {
	text, err := walk.Clipboard().Text()
	if err != nil || strings.TrimSpace(text) == "" {
		walk.MsgBox(g.mw, appName, "The clipboard is empty.\r\nIn the panel copy an account link or the Snell line, then press Import (or use File... for a .yaml file).", walk.MsgBoxIconInformation)
		return
	}
	g.importText(text)
}

// importFile reads a text file: a Clash/mihomo .yaml with Snell proxies, a Surge config, or a list of links.
func (g *gui) importFile() {
	dlg := &walk.FileDialog{
		Title:  "Import profiles from a file",
		Filter: "YAML / config / text (*.yaml;*.yml;*.conf;*.txt)|*.yaml;*.yml;*.conf;*.txt|All files (*.*)|*.*",
	}
	if ok, err := dlg.ShowOpen(g.mw); err != nil || !ok {
		return
	}
	f, err := os.Open(dlg.FilePath)
	if err != nil {
		walk.MsgBox(g.mw, appName, err.Error(), walk.MsgBoxIconWarning)
		return
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, 1<<20))
	if err != nil {
		walk.MsgBox(g.mw, appName, err.Error(), walk.MsgBoxIconWarning)
		return
	}
	g.importText(string(b))
}

// importText creates profiles from text copied in the CK.VPN panel (ssh:// links, a Snell line,
// the subscription URL) or read from a file (Snell YAML).
func (g *gui) importText(text string) {
	go func() {
		profs, err := ImportFromText(text)
		g.mw.Synchronize(func() {
			if err != nil {
				walk.MsgBox(g.mw, appName, err.Error(), walk.MsgBoxIconWarning)
				return
			}
			names, err := storeImported(g.app.store, profs)
			if len(names) > 0 {
				g.reloadProfiles(names[0])
				g.app.logf("imported %d profile(s): %s", len(names), strings.Join(names, ", "))
			}
			if err != nil {
				walk.MsgBox(g.mw, appName, "Import stopped: "+err.Error(), walk.MsgBoxIconError)
				return
			}
			walk.MsgBox(g.mw, appName, fmt.Sprintf("Imported %d profile(s):\r\n%s", len(names), strings.Join(names, "\r\n")), walk.MsgBoxIconInformation)
		})
	}()
}

// profileTag is the short protocol label shown next to a profile's name.
func profileTag(p *Profile) string {
	switch {
	case p.isVLESS():
		if l, err := vless.ParseLink(p.Link); err == nil {
			return l.Tag()
		}
		return "VLESS"
	case p.isHY2():
		if l, err := vless.ParseHy2Link(p.Link); err == nil {
			return vless.Hy2Tag(l)
		}
		return "Hysteria2"
	case p.isAWG():
		if c, err := awg.Parse(p.Conf); err == nil {
			return c.Protocol()
		}
		return "AmneziaWG"
	case p.isSnell():
		v := p.SnellVersion
		if v < 1 || v > 5 {
			v = 5
		}
		t := fmt.Sprintf("Snell v%d", v)
		if p.Obfs != "" {
			t += " " + p.Obfs
		}
		return t
	case p.Transport == "tls":
		return "SSH + TLS"
	}
	return "SSH"
}

func (g *gui) deleteSelected() {
	p := g.selected()
	if p == nil {
		return
	}
	if walk.MsgBox(g.mw, appName, "Delete profile \""+p.Name+"\"?", walk.MsgBoxYesNo|walk.MsgBoxIconQuestion) == win.IDYES {
		g.app.store.Delete(p.Name)
		g.reloadProfiles("")
	}
}

func (g *gui) toggle() {
	s := g.app.Snapshot().State
	if s == "connected" || s == "connecting" {
		go g.app.Disconnect()
		return
	}
	p := g.selected()
	if p == nil {
		walk.MsgBox(g.mw, appName, "Create a profile first (New).", walk.MsgBoxIconInformation)
		return
	}
	go func() {
		if err := g.app.Connect(p.Name); err != nil {
			g.mw.Synchronize(func() { g.refresh() })
		}
	}()
}

func (g *gui) refresh() {
	g.snap = g.app.Snapshot()
	s := g.snap
	switch s.State {
	case "connected", "connecting":
		g.conn.set("Disconnect", cErr, walk.RGB(255, 255, 255))
	default:
		g.conn.set("Connect", cPrim, cPrimDk)
	}
	g.conn.enabled = s.State != "connecting" && !g.pingBusy // not while the probes run
	if g.pvConn != nil {
		if s.State == "connected" || s.State == "connecting" {
			g.pvConn.set("Disconnect", cErr, walk.RGB(255, 255, 255))
		} else {
			g.pvConn.set("Connect", cPrim, cPrimDk)
		}
		g.pvConn.enabled = s.State != "connecting"
	}
	g.hero.Invalidate()
	if g.cur == 2 && g.pv != nil {
		g.pv.invalidate()
	}
	g.dash.tick(s)
	if s.LogSeq != g.logCount {
		g.logCount = s.LogSeq
		g.logs.SetText(strings.Join(s.Logs, "\r\n"))
		g.logs.SendMessage(win.EM_SCROLLCARET, 0, 0)
		n := g.logs.TextLength()
		g.logs.SetTextSelection(n, n)
		g.logs.SendMessage(win.EM_SCROLLCARET, 0, 0)
	}
	if g.ni != nil {
		tip := appName + " - " + stateText(s.State)
		if s.State == "connected" && s.PingMs >= 0 {
			tip += fmt.Sprintf(" - %d ms", s.PingMs)
		}
		g.ni.SetToolTip(tip)
	}
}

func stateText(s string) string {
	switch s {
	case "connected":
		return "Connected"
	case "connecting":
		return "Connecting..."
	case "error":
		return "Error"
	}
	return "Disconnected"
}

func (g *gui) paintHero(c *walk.Canvas, _ walk.Rectangle) error {
	r := g.hero.ClientBoundsPixels()
	dpi := c.DPI()
	px := func(v int) int { return v * dpi / 96 }
	backdropFill(c, g.hero, r)

	// logo + title
	lg := walk.Rectangle{X: px(16), Y: px(16), Width: px(52), Height: px(52)}
	if g.logo != nil {
		c.DrawBitmapWithOpacityPixels(g.logo, lg, 255)
	}
	c.DrawTextPixels("CK Client", font(17, walk.FontBold), cText,
		walk.Rectangle{X: px(80), Y: px(16), Width: r.Width - px(96), Height: px(30)}, walk.TextLeft|walk.TextSingleLine)
	c.DrawTextPixels("SSH  ·  UDPGW  ·  VPN", font(9, 0), cMuted,
		walk.Rectangle{X: px(80), Y: px(46), Width: r.Width - px(96), Height: px(22)}, walk.TextLeft|walk.TextSingleLine)

	// status card
	card := walk.Rectangle{X: px(16), Y: px(84), Width: r.Width - px(32), Height: px(152)}
	drawGlassTint(c, card, px(16), 0x8b5cf6)

	col := cMuted
	switch g.snap.State {
	case "connected":
		col = cOK
	case "connecting":
		col = cWarn
	case "error":
		col = cErr
	}
	d := px(14)
	c.FillEllipsePixels(brush(col), walk.Rectangle{X: card.X + px(18), Y: card.Y + px(20), Width: d, Height: d})
	title := stateText(g.snap.State)
	if g.snap.Active != "" && g.snap.State != "idle" {
		title += "  -  " + g.snap.Active
	}
	c.DrawTextPixels(title, font(12, walk.FontBold), cText,
		walk.Rectangle{X: card.X + px(42), Y: card.Y + px(13), Width: card.Width - px(60), Height: px(28)}, walk.TextLeft|walk.TextSingleLine|walk.TextEndEllipsis)

	sub := ""
	switch {
	case g.snap.State == "error":
		sub = g.snap.Err
	case g.snap.State == "connected" && !g.snap.Since.IsZero():
		sub = "Connected for " + time.Since(g.snap.Since).Round(time.Second).String()
	}
	if sub != "" {
		sc := cMuted
		if g.snap.State == "error" {
			sc = cErr
		}
		c.DrawTextPixels(sub, font(9, 0), sc,
			walk.Rectangle{X: card.X + px(18), Y: card.Y + px(46), Width: card.Width - px(36), Height: px(40)},
			walk.TextLeft|walk.TextWordbreak|walk.TextEndEllipsis)
	}

	// stats
	ping, pingCol := "-", cText
	if g.snap.State == "connected" {
		switch ms := g.snap.PingMs; {
		case !g.snap.Link:
			ping, pingCol = "reconnecting", cWarn
		case ms < 0:
			ping, pingCol = "...", cMuted
		default:
			ping = fmt.Sprintf("%d ms", ms)
			switch {
			case ms < 120:
				pingCol = cOK
			case ms < 300:
				pingCol = cWarn
			default:
				pingCol = cErr
			}
		}
	}
	stats := [][2]string{{"UPLOAD", fmtBytes(g.snap.Up)}, {"DOWNLOAD", fmtBytes(g.snap.Down)}, {"PING", ping}}
	cw := (card.Width - px(36)) / 3
	for i, s := range stats {
		x := card.X + px(18) + i*cw
		c.DrawTextPixels(s[0], font(8, 0), cMuted, walk.Rectangle{X: x, Y: card.Y + px(92), Width: cw, Height: px(18)}, walk.TextLeft|walk.TextSingleLine)
		vc := cText
		if i == 2 {
			vc = pingCol
		}
		c.DrawTextPixels(s[1], font(11, walk.FontBold), vc, walk.Rectangle{X: x, Y: card.Y + px(110), Width: cw, Height: px(26)}, walk.TextLeft|walk.TextSingleLine)
	}
	return nil
}

// ---------------------------------------------------------------- profile editor

func (g *gui) edit(p *Profile) {
	if p != nil && p.isVLESS() {
		walk.MsgBox(g.mw, appName, "VLESS accounts come from their link. To change one, delete it and import the new vless:// link (Import from the clipboard).", walk.MsgBoxIconInformation)
		return
	}
	if p != nil && p.isHY2() {
		walk.MsgBox(g.mw, appName, "Hysteria2 accounts come from their link. To change one, delete it and import the new hysteria2:// link (Import from the clipboard).", walk.MsgBoxIconInformation)
		return
	}
	if p != nil && p.isAWG() {
		walk.MsgBox(g.mw, appName, "WireGuard / AmneziaWG profiles come from their .conf file. To change one, delete it and import the new file (Profiles > File... or Import from the clipboard).", walk.MsgBoxIconInformation)
		return
	}
	isNew := p == nil
	if isNew {
		p = &Profile{UdpgwEnabled: true}
		p.applyDefaults()
	}
	dlg, err := walk.NewDialog(g.mw)
	if err != nil {
		return
	}
	title := "Edit profile"
	if isNew {
		title = "New profile"
	}
	dlg.SetTitle(title)
	dlg.SetBackground(brush(cBG))
	dlg.SetIcon(g.mw.Icon())
	vl := walk.NewVBoxLayout()
	vl.SetMargins(walk.Margins{HNear: 14, VNear: 12, HFar: 8, VFar: 12})
	vl.SetSpacing(8)
	dlg.SetLayout(vl)

	// The fields live in a scrolling area: the form is long (and changes height when the protocol
	// changes), and a fixed button bar below it must never stretch or leave stale paint behind.
	scroll, _ := walk.NewScrollView(dlg)
	scroll.SetBackground(brush(cBG))
	scroll.SetScrollbars(false, true)
	sl := walk.NewVBoxLayout()
	sl.SetMargins(walk.Margins{HNear: 4, VNear: 0, HFar: 12, VFar: 4})
	sl.SetSpacing(6)
	scroll.SetLayout(sl)
	darkControl(scroll, "DarkMode_Explorer")

	label := func(t string) *walk.Label {
		l, _ := walk.NewLabel(scroll)
		l.SetText(t)
		l.SetTextColor(cMuted)
		l.SetFont(font(9, 0))
		return l
	}
	input := func(v string) *walk.LineEdit {
		e, _ := walk.NewLineEdit(scroll)
		e.SetText(v)
		e.SetBackground(brush(cInput))
		e.SetTextColor(cText)
		e.SetFont(font(10, 0))
		darkControl(e, "DarkMode_CFD")
		return e
	}
	combo := func(items []string, idx int) *walk.ComboBox {
		c, _ := walk.NewComboBox(scroll)
		c.SetFont(font(10, 0))
		c.SetModel(items)
		c.SetCurrentIndex(idx)
		darkControl(c, "DarkMode_CFD")
		return c
	}

	var sshW, snellW []walk.Widget // shown depending on the protocol
	ssh := func(ws ...walk.Widget) { sshW = append(sshW, ws...) }
	snl := func(ws ...walk.Widget) { snellW = append(snellW, ws...) }
	section := func(title string) *walk.Label { // small accent heading that groups the fields below it
		l, _ := walk.NewLabel(scroll)
		l.SetText(strings.ToUpper(title))
		l.SetTextColor(cPrim)
		l.SetFont(font(8, walk.FontBold))
		return l
	}
	hint := func(t string) *walk.Label {
		l, _ := walk.NewLabel(scroll)
		l.SetText(t)
		l.SetTextColor(cMuted)
		l.SetFont(font(8, 0))
		return l
	}

	// ---- profile
	label("Profile name")
	eName := input(p.Name)
	eName.SetReadOnly(!isNew)
	label("Protocol")
	cType := combo([]string{"SSH (with UDPGW)", "Snell"}, map[bool]int{true: 1, false: 0}[p.isSnell()])

	// ---- server
	section("Server")
	label("Server (IP or domain)")
	eHost := input(p.Host)
	label("Port")
	ePort := input(strconv.Itoa(p.Port))

	// ---- SSH only
	ssh(section("SSH login"))
	ssh(label("Username"))
	eUser := input(p.User)
	ssh(eUser)
	ssh(label("Password" + map[bool]string{true: " (leave empty to keep the saved one)", false: ""}[!isNew && p.Password != ""]))
	ePass := input("")
	ePass.SetPasswordMode(true)
	ssh(ePass)
	ssh(label("Private key (optional, PEM text)"))
	eKey, _ := walk.NewTextEdit(scroll)
	eKey.SetBackground(brush(cInput))
	eKey.SetTextColor(cText)
	eKey.SetFont(font(8, 0))
	eKey.SetMinMaxSize(walk.Size{Height: 52}, walk.Size{Height: 52})
	darkControl(eKey, "DarkMode_Explorer")
	ssh(eKey)

	ssh(section("SSH connection"))
	ssh(label("Transport"))
	cTr := combo([]string{"SSH direct", "SSH over TLS (SNI)"}, map[bool]int{true: 1, false: 0}[p.Transport == "tls"])
	ssh(cTr)
	ssh(label("SNI (TLS only)"))
	eSNI := input(p.SNI)
	ssh(eSNI)
	ssh(label("UDPGW (UDP for games, calls, DNS)"))
	cGW := combo([]string{"Enabled", "Disabled"}, map[bool]int{true: 0, false: 1}[p.UdpgwEnabled])
	ssh(cGW)
	ssh(label("UDPGW address (as seen from the server)"))
	eGW := input(p.UdpgwAddr)
	ssh(eGW)

	// ---- Snell only (same options as Settings > Snell / the Snell accounts of the CK.VPN panel)
	snl(section("Snell"))
	snl(label("PSK" + map[bool]string{true: " (leave empty to keep the saved one)", false: ""}[!isNew && p.PSK != ""]))
	ePSK := input("")
	snl(ePSK)
	snl(hint("Copy it from the panel (16-64 letters and digits), or import the account's line."))
	snl(label("Snell version (as shown in the panel or in your server's config)"))
	verList := []int{5, 4, 3, 2, 1} // 5 is the CK.VPN panel's default (6 is not supported yet)
	verIdx := 0
	for i, v := range verList {
		if v == p.SnellVersion {
			verIdx = i
		}
	}
	cVer := combo([]string{"5", "4", "3", "2", "1"}, verIdx)
	snl(cVer)
	snl(hint("v4/v5: padded protocol (a v5 server accepts it). v3: TCP + UDP. v1/v2: TCP only (DNS goes over TCP)."))
	snl(label("Obfuscation (must match the server)"))
	obfsItems := []string{"off", "http", "tls"}
	obfsIdx := 0
	for i, o := range obfsItems {
		if o == p.Obfs {
			obfsIdx = i
		}
	}
	cObfs := combo(obfsItems, obfsIdx)
	snl(cObfs)
	snl(label("Obfs host (default bing.com)"))
	eObfsHost := input(p.ObfsHost)
	snl(eObfsHost)

	// ---- network
	section("Network")
	label("Mode")
	modes := []string{"VPN (all apps)", "SOCKS5 proxy only"}
	cMode := combo(modes, map[bool]int{true: 1, false: 0}[p.Mode == "proxy"])
	label("DNS servers (comma separated)")
	eDNS := input(strings.Join(p.DNS, ","))
	label("Ping target host:port (measured through the server; \"off\" = no ping)")
	ePing := input(p.PingTarget)
	label("Local SOCKS5 port (proxy mode)")
	eSocks := input(strconv.Itoa(p.SocksPort))

	applyType := func() {
		isSnell := cType.CurrentIndex() == 1
		for _, w := range sshW {
			w.SetVisible(!isSnell)
		}
		for _, w := range snellW {
			w.SetVisible(isSnell)
		}
	}
	applyType()
	cType.CurrentIndexChanged().Attach(applyType)

	bar, _ := walk.NewComposite(dlg)
	bar.SetBackground(brush(cBG))
	bar.SetMinMaxSize(walk.Size{Height: 56}, walk.Size{Height: 56})
	bl := walk.NewHBoxLayout()
	bl.SetMargins(walk.Margins{VNear: 8, HFar: 6})
	bl.SetSpacing(10)
	bar.SetLayout(bl)
	f := font(10, walk.FontBold)
	save := newFlatButton(bar, "Save", cPrim, cPrimDk, f, func() {
		port, e1 := strconv.Atoi(strings.TrimSpace(ePort.Text()))
		sp, e2 := strconv.Atoi(strings.TrimSpace(eSocks.Text()))
		if e1 != nil || e2 != nil {
			walk.MsgBox(dlg, appName, "Port must be a number.", walk.MsgBoxIconWarning)
			return
		}
		isSnell := cType.CurrentIndex() == 1
		np := &Profile{
			Name: strings.TrimSpace(eName.Text()), Host: strings.TrimSpace(eHost.Text()), Port: port,
			User: strings.TrimSpace(eUser.Text()), Password: ePass.Text(), PrivateKey: strings.TrimSpace(eKey.Text()),
			Mode: []string{"vpn", "proxy"}[max(cMode.CurrentIndex(), 0)], Transport: []string{"direct", "tls"}[max(cTr.CurrentIndex(), 0)],
			SNI: strings.TrimSpace(eSNI.Text()), UdpgwEnabled: cGW.CurrentIndex() == 0, UdpgwAddr: strings.TrimSpace(eGW.Text()),
			SocksPort: sp, PingTarget: strings.TrimSpace(ePing.Text()),
		}
		for _, d := range strings.Split(eDNS.Text(), ",") {
			if d = strings.TrimSpace(d); d != "" {
				np.DNS = append(np.DNS, d)
			}
		}
		if pt := strings.ToLower(np.PingTarget); pt != "" && pt != "off" {
			if _, _, err := net.SplitHostPort(np.PingTarget); err != nil {
				walk.MsgBox(dlg, appName, "Ping target must look like host:port (for example 1.1.1.1:443) or \"off\".", walk.MsgBoxIconWarning)
				return
			}
		}
		if isSnell {
			np.Type = "snell"
			np.User, np.Password, np.PrivateKey = "", "", ""
			np.Transport, np.SNI, np.UdpgwEnabled = "direct", "", true
			np.PSK = strings.TrimSpace(ePSK.Text())
			np.Obfs = []string{"", "http", "tls"}[max(cObfs.CurrentIndex(), 0)]
			np.ObfsHost = strings.TrimSpace(eObfsHost.Text())
			np.SnellVersion = verList[max(cVer.CurrentIndex(), 0)]
		} else {
			np.Type = "ssh"
		}
		if np.Name == "" || np.Host == "" || (!isSnell && np.User == "") {
			walk.MsgBox(dlg, appName, "Name and server are required (and the username for SSH).", walk.MsgBoxIconWarning)
			return
		}
		if old := g.app.store.Get(np.Name); old != nil {
			if np.Password == "" {
				np.Password = old.Password
			}
			if np.PrivateKey == "" {
				np.PrivateKey = old.PrivateKey
			}
			if np.PSK == "" {
				np.PSK = old.PSK
			}
			if isSnell {
				np.Password, np.PrivateKey = "", ""
			} else {
				np.PSK = ""
			}
		}
		if isSnell && np.PSK == "" {
			walk.MsgBox(dlg, appName, "Enter the Snell PSK.", walk.MsgBoxIconWarning)
			return
		}
		if !isSnell && np.Password == "" && np.PrivateKey == "" {
			walk.MsgBox(dlg, appName, "Enter a password or a private key.", walk.MsgBoxIconWarning)
			return
		}
		if err := g.app.store.Put(np); err != nil {
			walk.MsgBox(dlg, appName, err.Error(), walk.MsgBoxIconError)
			return
		}
		g.reloadProfiles(np.Name)
		dlg.Accept()
	})
	save.SetMinMaxSize(walk.Size{Height: 40}, walk.Size{Height: 40})
	cancel := newFlatButton(bar, "Cancel", cCard, cText, f, func() { dlg.Cancel() })
	cancel.SetMinMaxSize(walk.Size{Height: 40}, walk.Size{Height: 40})
	if !isNew {
		fg := newFlatButton(bar, "Forget host key", cCard, cMuted, font(8, 0), func() {
			g.app.store.PinHostKey(p.Name, "")
			walk.MsgBox(dlg, appName, "Saved server key removed. It will be trusted again on the next connect.", walk.MsgBoxIconInformation)
		})
		fg.SetMinMaxSize(walk.Size{Height: 40}, walk.Size{Height: 40})
	}

	// a fixed width, and a height that fits the screen (the form scrolls inside)
	dpi := dlg.DPI()
	hDIP := int(win.GetSystemMetrics(win.SM_CYSCREEN))*96/dpi - 140
	if hDIP > 720 {
		hDIP = 720
	}
	if hDIP < 360 {
		hDIP = 360
	}
	dlg.SetMinMaxSize(walk.Size{Width: 440, Height: 360}, walk.Size{Width: 440})
	dlg.SetSize(walk.Size{Width: 440, Height: hDIP})
	darkTitleBar(dlg)
	dlg.Run()
}
