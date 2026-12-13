package main

import (
	"fmt"
	"strconv"
	"strings"
	"sync"

	"github.com/lxn/walk"

	"ckclient/awg"
	"ckclient/vless"
)

// The Profiles page as list + details: a short list of the profiles on the left, the facts of the
// selected profile on the right with its own Connect / Edit / Delete underneath.

type profilesView struct {
	g      *gui
	list   *walk.CustomWidget
	detail *walk.CustomWidget
	mu     sync.Mutex
	scroll int // pixels the list is scrolled
	right  *walk.Composite
	probe  map[string]probeRes // "Ping all" results by profile name (mu)

	selMode bool            // "Select": rows get check boxes and a click ticks them (mu)
	checked map[string]bool // ticked profiles by name (mu)
}

const (
	pvRowH   = 58 // DIP
	pvRowGap = 8
)

func newProfilesView(parent walk.Container, g *gui) *profilesView {
	v := &profilesView{g: g}
	body, _ := walk.NewComposite(parent)
	body.SetBackground(brush(cBG))
	g.bdReg(body)
	bl := walk.NewHBoxLayout()
	bl.SetMargins(walk.Margins{})
	bl.SetSpacing(12)
	body.SetLayout(bl)

	v.list, _ = walk.NewCustomWidgetPixels(body, 0, v.paintList)
	v.list.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	v.list.SetMinMaxSize(walk.Size{Width: 200, Height: 200}, walk.Size{Width: 270})
	v.list.MouseDown().Attach(func(x, y int, b walk.MouseButton) {
		if b != walk.LeftButton {
			return
		}
		i := v.rowAt(y)
		if i < 0 {
			return
		}
		v.mu.Lock()
		sm := v.selMode
		if sm {
			n := v.g.profiles[i].Name
			if v.checked[n] {
				delete(v.checked, n)
			} else {
				v.checked[n] = true
			}
		}
		v.mu.Unlock()
		if sm {
			v.list.Invalidate()
			g.selChanged()
			return
		}
		if i != g.cmb.CurrentIndex() {
			g.cmb.SetCurrentIndex(i)
		}
	})
	v.list.MouseWheel().Attach(func(x, y int, b walk.MouseButton) {
		d := int(int32(uint32(b)) >> 16) // wheel delta in the high word
		v.mu.Lock()
		v.scroll -= d / 120 * v.px(pvRowH+pvRowGap)
		v.clamp()
		v.mu.Unlock()
		v.list.Invalidate()
	})

	right, _ := walk.NewComposite(body)
	right.SetBackground(brush(cBG))
	g.bdReg(right)
	rl := walk.NewVBoxLayout()
	rl.SetMargins(walk.Margins{})
	rl.SetSpacing(10)
	right.SetLayout(rl)
	v.detail, _ = walk.NewCustomWidgetPixels(right, 0, v.paintDetail)
	v.detail.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	v.detail.SetMinMaxSize(walk.Size{Width: 220, Height: 200}, walk.Size{})
	v.right = right
	return v
}

func (v *profilesView) px(d int) int { return d * v.g.mw.DPI() / 96 }

// clamp keeps the scroll offset inside the list (v.mu held).
func (v *profilesView) clamp() {
	total := len(v.g.profiles) * v.px(pvRowH+pvRowGap)
	max := total - v.list.ClientBoundsPixels().Height
	if max < 0 {
		max = 0
	}
	if v.scroll > max {
		v.scroll = max
	}
	if v.scroll < 0 {
		v.scroll = 0
	}
}

func (v *profilesView) rowAt(y int) int {
	v.mu.Lock()
	defer v.mu.Unlock()
	step := v.px(pvRowH + pvRowGap)
	i := (y + v.scroll) / step
	if (y+v.scroll)%step > v.px(pvRowH) || i < 0 || i >= len(v.g.profiles) {
		return -1
	}
	return i
}

// sync follows the selection (the combo box on Home is the single source of truth).
func (v *profilesView) sync() {
	v.mu.Lock()
	step := v.px(pvRowH + pvRowGap)
	i := v.g.cmb.CurrentIndex()
	h := v.list.ClientBoundsPixels().Height
	if i >= 0 { // keep the selected row in view
		if top := i * step; top < v.scroll {
			v.scroll = top
		} else if bot := top + v.px(pvRowH); bot > v.scroll+h {
			v.scroll = bot - h
		}
	}
	v.clamp()
	v.mu.Unlock()
	v.invalidate()
}

func (v *profilesView) invalidate() {
	v.list.Invalidate()
	v.detail.Invalidate()
}

func (v *profilesView) live(p *Profile) (active bool, state string, ping int64) {
	s := v.g.snap
	return s.State != "idle" && s.Active == p.Name, s.State, s.PingMs
}

func (v *profilesView) paintList(c *walk.Canvas, _ walk.Rectangle) error {
	r := v.list.ClientBoundsPixels()
	backdropFill(c, v.list, r)
	profs := v.g.profiles
	if len(profs) == 0 {
		c.DrawTextPixels("No profiles yet.\nImport a link, a .conf file or a Snell line with the buttons above.", font(9, 0), cMuted, r, walk.TextCenter|walk.TextVCenter|walk.TextWordbreak)
		return nil
	}
	v.mu.Lock()
	scroll := v.scroll
	v.mu.Unlock()
	sel := v.g.cmb.CurrentIndex()
	for i, p := range profs {
		y := i*v.px(pvRowH+pvRowGap) - scroll
		if y+v.px(pvRowH) < 0 || y > r.Height {
			continue
		}
		row := walk.Rectangle{X: 0, Y: y, Width: r.Width, Height: v.px(pvRowH)}
		col, _ := protoColor(p)
		if i == sel { // an accent ring around the selected row
			c.FillRoundedRectanglePixels(brush(col), row, walk.Size{Width: v.px(16), Height: v.px(16)})
			drawGlassTint(c, walk.Rectangle{X: row.X + 2, Y: row.Y + 2, Width: row.Width - 4, Height: row.Height - 4}, v.px(14), tintOf(col))
		} else {
			drawGlassTint(c, row, v.px(16), cyanTint)
		}
		active, state, ping := v.live(p)
		dot := cMuted
		if active {
			dot = cWarn
			if state == "connected" {
				dot = cOK
			}
		}
		v.mu.Lock()
		selMode, ticked := v.selMode, v.checked[p.Name]
		v.mu.Unlock()
		if selMode { // a check box instead of the status dot
			bx := walk.Rectangle{X: v.px(11), Y: y + v.px(11), Width: v.px(15), Height: v.px(15)}
			if ticked {
				c.FillRoundedRectanglePixels(brush(cPrim), bx, walk.Size{Width: v.px(4), Height: v.px(4)})
				c.DrawTextPixels("✓", font(8, walk.FontBold), cPrimDk, bx, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
			} else {
				c.FillRoundedRectanglePixels(brush(cMuted), bx, walk.Size{Width: v.px(4), Height: v.px(4)})
				c.FillRoundedRectanglePixels(brush(cCard), walk.Rectangle{X: bx.X + 2, Y: bx.Y + 2, Width: bx.Width - 4, Height: bx.Height - 4}, walk.Size{Width: v.px(3), Height: v.px(3)})
			}
		} else {
			c.FillEllipsePixels(brush(dot), walk.Rectangle{X: v.px(14), Y: y + v.px(14), Width: v.px(9), Height: v.px(9)})
		}
		nameCol := cMuted
		if i == sel {
			nameCol = cText
		}
		nameW := row.Width - v.px(40)
		v.mu.Lock()
		pr, havePr := v.probe[p.Name]
		v.mu.Unlock()
		if havePr && !(active && state == "connected") { // the "Ping all" answer, right-aligned on the name line
			txt, pc := pr.label()
			rw := v.px(78)
			nameW -= rw
			c.DrawTextPixels(txt, font(9, walk.FontBold), pc, walk.Rectangle{X: row.Width - rw - v.px(10), Y: y + v.px(8), Width: rw, Height: v.px(22)}, walk.TextRight|walk.TextVCenter|walk.TextSingleLine)
		}
		c.DrawTextPixels(p.Name, font(10, walk.FontBold), nameCol, walk.Rectangle{X: v.px(30), Y: y + v.px(8), Width: nameW, Height: v.px(22)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
		sub := profileTag(p)
		if active && state == "connected" && ping >= 0 {
			sub += fmt.Sprintf("  ·  %d ms", ping)
		}
		c.DrawTextPixels(sub, font(8, 0), col, walk.Rectangle{X: v.px(30), Y: y + v.px(31), Width: row.Width - v.px(40), Height: v.px(18)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	}
	return nil
}

// facts lists what is worth knowing about a profile, by type.
func profileFacts(p *Profile) [][2]string {
	f := [][2]string{{"Server", p.Host + ":" + strconv.Itoa(p.Port)}}
	switch {
	case p.isVLESS():
		if l, err := vless.ParseLink(p.Link); err == nil {
			m := l.Map
			sec := "none"
			if _, ok := m["reality-opts"]; ok {
				sec = "REALITY"
			} else if m["tls"] == true {
				sec = "TLS"
			}
			add := func(label, key string) {
				if s, _ := m[key].(string); s != "" {
					f = append(f, [2]string{label, s})
				}
			}
			f = append(f, [2]string{"Security", sec})
			add("Transport", "network")
			add("SNI", "servername")
			add("Fingerprint", "client-fingerprint")
			add("Flow", "flow")
		}
	case p.isHY2():
		if l, err := vless.ParseHy2Link(p.Link); err == nil {
			m := l.Map
			add := func(label, key string) {
				if s, _ := m[key].(string); s != "" {
					f = append(f, [2]string{label, s})
				}
			}
			f = append(f, [2]string{"Transport", "QUIC / UDP"})
			add("SNI", "sni")
			add("Obfuscation", "obfs")
			add("Port hopping", "ports")
			if m["skip-cert-verify"] == true {
				f = append(f, [2]string{"Certificate", "not verified (insecure)"})
			} else if m["fingerprint"] != nil {
				f = append(f, [2]string{"Certificate", "pinned"})
			}
		}
	case p.isAWG():
		if c, err := awg.Parse(p.Conf); err == nil {
			f = append(f, [2]string{"Protocol", c.Protocol()}, [2]string{"Address", p.Address}, [2]string{"MTU", strconv.Itoa(c.MTU)})
			if len(p.DNS) > 0 {
				f = append(f, [2]string{"DNS", strings.Join(p.DNS, ", ")})
			}
		}
	case p.isSnell():
		v := p.SnellVersion
		if v < 1 || v > 5 {
			v = 5
		}
		obfs := "off"
		if p.Obfs != "" {
			obfs = p.Obfs
		}
		udp := "no"
		if v >= 3 {
			udp = "yes"
		}
		f = append(f, [2]string{"Version", "v" + strconv.Itoa(v)}, [2]string{"Obfuscation", obfs}, [2]string{"UDP", udp})
	default:
		tr := "SSH"
		if p.Transport == "tls" {
			tr = "SSH over TLS"
			if p.SNI != "" {
				tr += " (" + p.SNI + ")"
			}
		}
		udpgw := "off"
		if p.UdpgwEnabled {
			udpgw = p.UdpgwAddr
		}
		pinned := "not yet"
		if p.HostKey != "" {
			pinned = "pinned"
		}
		f = append(f, [2]string{"User", p.User}, [2]string{"Transport", tr}, [2]string{"UDPGW", udpgw}, [2]string{"Host key", pinned})
	}
	mode := "VPN (all apps)"
	if p.Mode == "proxy" && !p.isAWG() {
		mode = fmt.Sprintf("Proxy (SOCKS5 127.0.0.1:%d)", p.SocksPort)
	}
	return append(f, [2]string{"Mode", mode})
}

func (v *profilesView) paintDetail(c *walk.Canvas, _ walk.Rectangle) error {
	r := v.detail.ClientBoundsPixels()
	backdropFill(c, v.detail, r)
	p := v.g.selected()
	if p == nil {
		drawGlass(c, r, v.px(16))
		return nil
	}
	px := v.px
	col, _ := protoColor(p)
	drawGlassTint(c, r, px(16), tintOf(col))
	tag := profileTag(p)
	badge := walk.Rectangle{X: px(16), Y: px(16), Width: min(px(8*len(tag)+22), r.Width-px(32)), Height: px(22)}
	c.FillRoundedRectanglePixels(brush(walk.RGB(uint8(int(col.R())/4+10), uint8(int(col.G())/4+14), uint8(int(col.B())/4+22))), badge, walk.Size{Width: px(11), Height: px(11)})
	c.DrawTextPixels(tag, font(8, walk.FontBold), col, badge, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
	c.DrawTextPixels(p.Name, font(15, walk.FontBold), cText, walk.Rectangle{X: px(16), Y: px(46), Width: r.Width - px(32), Height: px(30)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	y := px(86)
	for _, kv := range profileFacts(p) {
		if y+px(24) > r.Height-px(40) {
			break
		}
		c.DrawTextPixels(kv[0], font(8, 0), cMuted, walk.Rectangle{X: px(16), Y: y, Width: px(92), Height: px(20)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
		c.DrawTextPixels(kv[1], font(9, 0), cText, walk.Rectangle{X: px(108), Y: y, Width: r.Width - px(124), Height: px(20)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
		y += px(24)
	}
	active, state, ping := v.live(p)
	line, lc := "Not connected", cMuted
	if active {
		switch state {
		case "connected":
			line, lc = "Connected", cOK
			if ping >= 0 {
				line = fmt.Sprintf("Connected  ·  %d ms", ping)
			}
		case "connecting":
			line, lc = "Connecting...", cWarn
		case "error":
			line, lc = "Error: "+v.g.snap.Err, cErr
		}
	}
	c.DrawTextPixels(line, font(10, walk.FontBold), lc, walk.Rectangle{X: px(16), Y: r.Height - px(34), Width: r.Width - px(32), Height: px(24)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	return nil
}

// protoColor is the colour of a protocol (badge, ring, glow) and its short symbol.
func protoColor(p *Profile) (walk.Color, string) {
	switch {
	case p.isVLESS():
		return walk.RGB(0x10, 0xb9, 0x81), "V"
	case p.isHY2():
		return walk.RGB(0xf5, 0x9e, 0x0b), "H"
	case p.isAWG():
		return walk.RGB(0xec, 0x48, 0x99), "A"
	case p.isSnell():
		return walk.RGB(0x8b, 0x5c, 0xf6), "S"
	}
	return cPrim, ">_"
}
