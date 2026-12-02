package main

import (
	"fmt"
	"image"
	"image/color"
	"math"
	"strconv"
	"sync"
	"time"

	"github.com/lxn/walk"
)

// The Profiles page as a cover-flow: the selected profile is a large glowing card in the middle,
// its neighbours stand beside it, tilted. GDI has no 3D, so a card face is drawn once (with GDI, so the
// text looks like the rest of the app), turned about its vertical axis in software (a perspective
// warp) and cached as a bitmap; moving between profiles glides position, size and transparency and
// cross-fades between the flat and the tilted picture.

type coverKey struct {
	name    string
	tag     string
	ping    int
	variant int // 0 flat, -1 tilted left, +1 tilted right
	w, h    int
	active  bool
	state   string
}

type cover struct {
	*walk.CustomWidget
	g           *gui
	pos, target float64
	run         bool
	mu          sync.Mutex
	cache       map[coverKey]*walk.Bitmap
	order       []coverKey
	glow        *walk.Bitmap
	glowW       int
}

const coverTilt = 42.0 // degrees

func newCover(parent walk.Container, g *gui) *cover {
	c := &cover{g: g, cache: map[coverKey]*walk.Bitmap{}}
	c.CustomWidget, _ = walk.NewCustomWidgetPixels(parent, 0, c.paint)
	c.SetMinMaxSize(walk.Size{Width: 300, Height: 260}, walk.Size{})
	c.MouseDown().Attach(func(x, y int, b walk.MouseButton) {
		if b != walk.LeftButton {
			return
		}
		if i := c.hit(x, y); i >= 0 && i != c.g.cmb.CurrentIndex() {
			c.g.cmb.SetCurrentIndex(i)
		}
	})
	return c
}

func (c *cover) dpi() int { return c.g.mw.DPI() }

// setSel glides to profile i (about 300 ms, ease-out).
func (c *cover) setSel(i int, animate bool) {
	c.mu.Lock()
	c.target = float64(i)
	if !animate {
		c.pos = c.target
	}
	start := animate && !c.run
	if start {
		c.run = true
	}
	c.mu.Unlock()
	c.Invalidate()
	if !start {
		return
	}
	go func() {
		t := time.NewTicker(16 * time.Millisecond)
		defer t.Stop()
		for range t.C {
			c.mu.Lock()
			d := c.target - c.pos
			if math.Abs(d) < 0.004 {
				c.pos = c.target
				c.run = false
				c.mu.Unlock()
				c.g.mw.Synchronize(func() { c.Invalidate() })
				return
			}
			c.pos += d * 0.2
			c.mu.Unlock()
			c.g.mw.Synchronize(func() { c.Invalidate() })
		}
	}()
}

// geometry of the card at fractional distance d from the middle: (x of the centre, scale, alpha)
func (c *cover) place(d float64, w, h, cw int) (cx int, scale float64, alpha float64) {
	ad := math.Abs(d)
	sign := 1.0
	if d < 0 {
		sign = -1
	}
	scale = 1 - 0.2*math.Min(ad, 2)
	off := math.Min(ad, 1)*0.62*float64(cw) + math.Max(0, math.Min(ad, 2)-1)*0.34*float64(cw)
	cx = w/2 + int(sign*off)
	alpha = math.Max(0, 1-0.28*math.Min(ad, 3))
	return
}

func (c *cover) cardSize(w, h int) (int, int) {
	cw := min(int(float64(w)*0.40), c.dpiPx(240))
	ch := min(int(float64(h)*0.80), c.dpiPx(300))
	return max(cw, c.dpiPx(150)), max(ch, c.dpiPx(190))
}

func (c *cover) dpiPx(v int) int { return v * c.dpi() / 96 }

func (c *cover) hit(x, y int) int {
	r := c.ClientBoundsPixels()
	cw, ch := c.cardSize(r.Width, r.Height)
	c.mu.Lock()
	pos := c.pos
	c.mu.Unlock()
	best, bestD := -1, 99.0
	for i := range c.g.profiles {
		d := float64(i) - pos
		cx, sc, _ := c.place(d, r.Width, r.Height, cw)
		hw, hh := int(float64(cw)*sc/2), int(float64(ch)*sc/2)
		if x >= cx-hw && x <= cx+hw && y >= r.Height/2-hh && y <= r.Height/2+hh && math.Abs(d) < bestD {
			best, bestD = i, math.Abs(d)
		}
	}
	return best
}

func protoColor(p *Profile) (walk.Color, string) {
	switch {
	case p.isVLESS():
		return walk.RGB(0x10, 0xb9, 0x81), "V"
	case p.isAWG():
		return walk.RGB(0xec, 0x48, 0x99), "A"
	case p.isSnell():
		return walk.RGB(0x8b, 0x5c, 0xf6), "S"
	}
	return cPrim, ">_"
}

func profAddr(p *Profile) string { return p.Host + ":" + strconv.Itoa(p.Port) }

// face draws one card (GDI) and returns it as an image with rounded, transparent corners.
func (c *cover) face(p *Profile, w, h int, ping int64, active bool, state string) *image.NRGBA {
	bm, err := walk.NewBitmapForDPI(walk.Size{Width: w, Height: h}, 96)
	if err != nil {
		return nil
	}
	defer bm.Dispose()
	cv, err := walk.NewCanvasFromImage(bm)
	if err != nil {
		return nil
	}
	px := func(v int) int { return v * c.dpi() / 96 }
	rect := walk.Rectangle{X: 0, Y: 0, Width: w, Height: h}
	cv.FillRectanglePixels(brush(cBG), rect)
	col, glyph := protoColor(p)
	drawGlassTint(cv, rect, px(18), tintOf(col))
	// protocol badge
	tag := profileTag(p)
	tw := px(8*len(tag)) + px(18)
	badge := walk.Rectangle{X: px(14), Y: px(14), Width: min(tw, w-px(28)), Height: px(22)}
	cv.FillRoundedRectanglePixels(brush(walk.RGB(uint8(int(col.R())/4+10), uint8(int(col.G())/4+14), uint8(int(col.B())/4+22))), badge, walk.Size{Width: px(11), Height: px(11)})
	cv.DrawTextPixels(tag, font(8, walk.FontBold), col, badge, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
	// big glyph in a disc
	d := min(px(70), h/4)
	disc := walk.Rectangle{X: (w - d) / 2, Y: px(52), Width: d, Height: d}
	cv.FillEllipsePixels(brush(col), disc)
	cv.DrawTextPixels(glyph, font(20, walk.FontBold), walk.RGB(0x06, 0x0b, 0x16), disc, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
	y := disc.Y + d + px(14)
	cv.DrawTextPixels(p.Name, font(12, walk.FontBold), cText, walk.Rectangle{X: px(10), Y: y, Width: w - px(20), Height: px(26)}, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	cv.DrawTextPixels(profAddr(p), font(8, 0), cMuted, walk.Rectangle{X: px(10), Y: y + px(26), Width: w - px(20), Height: px(18)}, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine|walk.TextEndEllipsis)
	if active {
		txt, tc := state, cWarn
		if state == "connected" {
			tc = cOK
			txt = "Connected"
			if ping >= 0 {
				txt = fmt.Sprintf("Connected · %d ms", ping)
			}
		}
		cv.DrawTextPixels(txt, font(10, walk.FontBold), tc, walk.Rectangle{X: px(10), Y: h - px(40), Width: w - px(20), Height: px(24)}, walk.TextCenter|walk.TextVCenter|walk.TextSingleLine)
	}
	cv.Dispose()
	src, err := bm.ToImage()
	if err != nil {
		return nil
	}
	out := image.NewNRGBA(image.Rect(0, 0, w, h))
	rad := px(18)
	for yy := 0; yy < h; yy++ {
		for xx := 0; xx < w; xx++ {
			cov := roundedCoverage(xx, yy, w, h, rad)
			if cov <= 0 {
				continue
			}
			s := src.RGBAAt(xx, yy)
			out.SetNRGBA(xx, yy, color.NRGBA{s.R, s.G, s.B, uint8(255 * cov)})
		}
	}
	return out
}

// bitmap returns the cached picture of a card (flat, or tilted to one side).
func (c *cover) bitmap(p *Profile, w, h, variant int, active bool, ping int64, state string) *walk.Bitmap {
	pb := -1
	if active && ping >= 0 {
		pb = int(ping/10) * 10
	}
	k := coverKey{p.Name, profileTag(p), pb, variant, w, h, active, map[bool]string{true: state, false: ""}[active]}
	c.mu.Lock()
	if bm, ok := c.cache[k]; ok {
		c.mu.Unlock()
		return bm
	}
	c.mu.Unlock()
	img := c.face(p, w, h, ping, active, state)
	if img == nil {
		return nil
	}
	if variant != 0 {
		img = turn(img, float64(variant)*coverTilt)
	}
	bm, err := walk.NewBitmapFromImageForDPI(img, 96)
	if err != nil {
		return nil
	}
	c.mu.Lock()
	c.cache[k] = bm
	c.order = append(c.order, k)
	if len(c.order) > 30 { // oldest pictures are disposed: bounded GDI use
		old := c.order[0]
		c.order = c.order[1:]
		if b := c.cache[old]; b != nil {
			b.Dispose()
		}
		delete(c.cache, old)
	}
	c.mu.Unlock()
	return bm
}

func (c *cover) paint(cv *walk.Canvas, _ walk.Rectangle) error {
	r := c.ClientBoundsPixels()
	backdropFill(cv, c.CustomWidget, r)
	profs := c.g.profiles
	if len(profs) == 0 {
		cv.DrawTextPixels("No profiles yet.\nImport a link, a .conf or a Snell line with the buttons above.", font(10, 0), cMuted, r, walk.TextCenter|walk.TextVCenter|walk.TextWordbreak)
		return nil
	}
	cw, ch := c.cardSize(r.Width, r.Height)
	c.mu.Lock()
	pos := c.pos
	c.mu.Unlock()
	snap := c.g.snap
	// farthest first, the middle one last
	order := make([]int, 0, len(profs))
	for i := range profs {
		if math.Abs(float64(i)-pos) < 3 {
			order = append(order, i)
		}
	}
	for a := 0; a < len(order); a++ {
		for b := a + 1; b < len(order); b++ {
			if math.Abs(float64(order[b])-pos) > math.Abs(float64(order[a])-pos) {
				order[a], order[b] = order[b], order[a]
			}
		}
	}
	for _, i := range order {
		p := profs[i]
		d := float64(i) - pos
		cx, sc, al := c.place(d, r.Width, r.Height, cw)
		w, h := int(float64(cw)*sc), int(float64(ch)*sc)
		rect := walk.Rectangle{X: cx - w/2, Y: r.Height/2 - h/2, Width: w, Height: h}
		active := snap.State != "idle" && snap.Active == p.Name
		t := math.Min(math.Abs(d), 1)
		if t < 0.02 { // the one in the middle: glow and a flat picture
			c.drawGlowAt(cv, rect)
		}
		flat := c.bitmap(p, cw, ch, 0, active, snap.PingMs, snap.State)
		if flat != nil && t < 0.98 {
			cv.DrawBitmapWithOpacityPixels(flat, rect, byte(255*al*(1-t)))
		}
		if t > 0.02 {
			v := 1
			if d < 0 {
				v = -1
			} // the card on the left is turned towards the middle
			side := c.bitmap(p, cw, ch, -v, active, snap.PingMs, snap.State)
			if side != nil {
				cv.DrawBitmapWithOpacityPixels(side, rect, byte(255*al*t))
			}
		}
	}
	return nil
}

// drawGlowAt paints a soft cyan halo behind the middle card.
func (c *cover) drawGlowAt(cv *walk.Canvas, r walk.Rectangle) {
	pad := c.dpiPx(26)
	w, h := r.Width+2*pad, r.Height+2*pad
	if c.glow == nil || c.glowW != w {
		img := image.NewNRGBA(image.Rect(0, 0, w, h))
		for y := 0; y < h; y++ {
			for x := 0; x < w; x++ {
				dx := math.Max(0, math.Max(float64(pad-x), float64(x-(w-pad))))
				dy := math.Max(0, math.Max(float64(pad-y), float64(y-(h-pad))))
				d := math.Hypot(dx, dy) / float64(pad)
				if d >= 1 {
					continue
				}
				a := math.Pow(1-d, 2.2) * 0.55
				img.SetNRGBA(x, y, color.NRGBA{6, 182, 212, uint8(255 * a)})
			}
		}
		if bm, err := walk.NewBitmapFromImageForDPI(img, 96); err == nil {
			if c.glow != nil {
				c.glow.Dispose()
			}
			c.glow, c.glowW = bm, w
		}
	}
	if c.glow != nil {
		cv.DrawBitmapWithOpacityPixels(c.glow, walk.Rectangle{X: r.X - pad, Y: r.Y - pad, Width: w, Height: h}, 255)
	}
}
