package main

import (
	"image"
	"image/color"
	"math"
	"sync"
	"time"

	"github.com/lxn/walk"
)

// ---- glass look: cards are bitmaps with a soft vertical gradient, a faint light from the top left,
// a bright 1 px top edge and a fading border; cached per size (steps of 8 px, at most 24 bitmaps,
// the oldest is disposed) so a resized window cannot leak GDI objects.

type glassKey [4]int // width, height, radius, tint (0xRRGGBB)

var (
	glassMu    sync.Mutex
	glassCache = map[glassKey]*walk.Bitmap{}
	glassOrder []glassKey
)

func glassBitmap(w, h, rad int, tint int) *walk.Bitmap {
	k := glassKey{(w + 7) / 8 * 8, (h + 7) / 8 * 8, rad, tint}
	glassMu.Lock()
	defer glassMu.Unlock()
	if bm, ok := glassCache[k]; ok {
		return bm
	}
	bm, err := walk.NewBitmapFromImageForDPI(renderGlass(k[0], k[1], rad, tint), 96)
	if err != nil {
		return nil
	}
	glassCache[k] = bm
	glassOrder = append(glassOrder, k)
	if len(glassOrder) > 24 {
		old := glassOrder[0]
		glassOrder = glassOrder[1:]
		if b := glassCache[old]; b != nil {
			b.Dispose()
		}
		delete(glassCache, old)
	}
	return bm
}

// roundedCoverage is the anti-aliased coverage (0..1) of pixel (x, y) in a w x h rounded rectangle.
func roundedCoverage(x, y, w, h, r int) float64 {
	fx, fy := float64(x)+0.5, float64(y)+0.5
	fr := float64(r)
	cx, cy := fx, fy
	switch {
	case fx < fr:
		cx = fr
	case fx > float64(w)-fr:
		cx = float64(w) - fr
	}
	switch {
	case fy < fr:
		cy = fr
	case fy > float64(h)-fr:
		cy = float64(h) - fr
	}
	d := math.Hypot(fx-cx, fy-cy)
	return math.Max(0, math.Min(1, fr-d+0.5))
}

func renderGlass(w, h, rad int, tint int) image.Image {
	tr, tg, tb := float64(tint>>16&255), float64(tint>>8&255), float64(tint&255)
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		ty := float64(y) / float64(h)
		for x := 0; x < w; x++ {
			cov := roundedCoverage(x, y, w, h, rad)
			if cov <= 0 {
				continue
			}
			tx := float64(x) / float64(w)
			// body: slate blue at the top, deep navy at the bottom, a cyan glow from the top left
			glow := math.Max(0, 1-(tx*0.9+ty*1.6)) * 0.55
			r := lerp(33, 14, ty)
			g := lerp(45, 21, ty)
			b := lerp(68, 37, ty)
			gl := math.Min(1, glow*1.15)
			r, g, b = lerp(r, tr, gl*0.30), lerp(g, tg, gl*0.30), lerp(b, tb, gl*0.30)
			// border ring: bright at the top, faint at the bottom
			edge := math.Min(float64(x), math.Min(float64(y), math.Min(float64(w-1-x), float64(h-1-y))))
			if edge < 1.2 {
				a := lerp(0.30, 0.07, ty) * (1.2 - edge) / 1.2
				r, g, b = lerp(r, 255, a), lerp(g, 255, a), lerp(b, 255, a)
			} else if y == 2 { // inner highlight right under the top edge
				r, g, b = lerp(r, 255, 0.07), lerp(g, 255, 0.07), lerp(b, 255, 0.07)
			}
			img.SetNRGBA(x, y, color.NRGBA{uint8(r), uint8(g), uint8(b), uint8(255 * cov)})
		}
	}
	return img
}

var cyanTint = 0x06b6d4

// drawGlass paints one glass card with the default cyan glow.
func drawGlass(c *walk.Canvas, r walk.Rectangle, rad int) { drawGlassTint(c, r, rad, cyanTint) }

// tintOf packs a colour for glassBitmap.
func tintOf(col walk.Color) int { return int(col.R())<<16 | int(col.G())<<8 | int(col.B()) }

// drawGlassTint paints one glass card whose top-left glow has the given colour.
func drawGlassTint(c *walk.Canvas, r walk.Rectangle, rad int, tint int) {
	if bm := glassBitmap(r.Width, r.Height, rad, tint); bm != nil {
		c.DrawImageStretchedPixels(bm, r)
		return
	}
	c.FillRoundedRectanglePixels(brush(cBorder), r, walk.Size{Width: rad, Height: rad})
	c.FillRoundedRectanglePixels(brush(cCard), walk.Rectangle{X: r.X + 1, Y: r.Y + 1, Width: r.Width - 2, Height: r.Height - 2}, walk.Size{Width: rad - 1, Height: rad - 1})
}

// ---- navigation with a pill that glides to the selected entry

type navBar struct {
	*walk.CustomWidget
	g     *gui
	items []string
	sel   int
	hover int
	y     float64 // current top of the pill (px), eased towards the target
	run   bool
	mu    sync.Mutex
	onSel func(int)
}

const navItemH = 40 // DIP
const navGap = 6    // DIP

func newNavBar(parent walk.Container, g *gui, items []string, onSel func(int)) *navBar {
	n := &navBar{g: g, items: items, hover: -1, onSel: onSel}
	n.CustomWidget, _ = walk.NewCustomWidgetPixels(parent, 0, n.paint)
	n.CustomWidget.SetPaintMode(walk.PaintBuffered) // no white erase flash, double buffered
	h := len(items)*(navItemH+navGap) + 4
	n.SetMinMaxSize(walk.Size{Width: 0, Height: h}, walk.Size{Width: 0, Height: h})
	n.y = -1
	n.MouseDown().Attach(func(x, y int, b walk.MouseButton) {
		if i := n.at(y); b == walk.LeftButton && i >= 0 {
			n.onSel(i)
		}
	})
	n.MouseMove().Attach(func(x, y int, b walk.MouseButton) {
		if i := n.at(y); i != n.hover {
			n.hover = i
			n.Invalidate()
		}
	})
	return n
}

func (n *navBar) dpi() int { return n.g.mw.DPI() }

func (n *navBar) at(y int) int {
	step := (navItemH + navGap) * n.dpi() / 96
	i := y / step
	if i < 0 || i >= len(n.items) || y%step > navItemH*n.dpi()/96 {
		return -1
	}
	return i
}

func (n *navBar) target() float64 { return float64(n.sel * (navItemH + navGap) * n.dpi() / 96) }

// setSel selects an entry and glides the pill there (about 250 ms, ease-out).
func (n *navBar) setSel(i int) {
	n.mu.Lock()
	n.sel = i
	if n.y < 0 { // first call: no animation
		n.y = n.target()
	}
	start := !n.run
	n.run = true
	n.mu.Unlock()
	n.Invalidate()
	if !start {
		return
	}
	go func() {
		t := time.NewTicker(16 * time.Millisecond)
		defer t.Stop()
		for range t.C {
			n.mu.Lock()
			d := n.target() - n.y
			if math.Abs(d) < 0.6 {
				n.y = n.target()
				n.run = false
				n.mu.Unlock()
				n.g.mw.Synchronize(func() { n.Invalidate() })
				return
			}
			n.y += d * 0.28
			n.mu.Unlock()
			n.g.mw.Synchronize(func() { n.Invalidate() })
		}
	}()
}

func (n *navBar) paint(c *walk.Canvas, _ walk.Rectangle) error {
	r := n.ClientBoundsPixels()
	backdropFill(c, n.CustomWidget, r)
	dpi := n.dpi()
	px := func(v int) int { return v * dpi / 96 }
	n.mu.Lock()
	py := int(n.y)
	sel := n.sel
	n.mu.Unlock()
	if py < 0 {
		py = n.targetLocked(sel)
	}
	pill := walk.Rectangle{X: 0, Y: py, Width: r.Width, Height: px(navItemH)}
	drawGlass(c, pill, px(12))
	c.FillRoundedRectanglePixels(brush(cPrim), walk.Rectangle{X: px(2), Y: py + px(10), Width: px(3), Height: px(navItemH - 20)}, walk.Size{Width: px(3), Height: px(3)})
	for i, t := range n.items {
		col := cMuted
		if i == sel {
			col = cPrim
		} else if i == n.hover {
			col = cText
		}
		c.DrawTextPixels(t, font(10, walk.FontBold), col,
			walk.Rectangle{X: px(16), Y: i * px(navItemH+navGap), Width: r.Width - px(16), Height: px(navItemH)}, walk.TextLeft|walk.TextVCenter|walk.TextSingleLine)
	}
	return nil
}

func (n *navBar) targetLocked(sel int) int { return sel * (navItemH + navGap) * n.dpi() / 96 }

// ---- gradient pills (primary buttons): left to right colour, a bright top edge, rounded, cached

type pillKey struct {
	w, h int
	a, b int
}

var (
	pillMu    sync.Mutex
	pillCache = map[pillKey]*walk.Bitmap{}
	pillOrder []pillKey
)

func pillBitmap(w, h int, a, b walk.Color) *walk.Bitmap {
	k := pillKey{w, h, tintOf(a), tintOf(b)}
	pillMu.Lock()
	defer pillMu.Unlock()
	if bm, ok := pillCache[k]; ok {
		return bm
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	rad := h / 3
	for y := 0; y < h; y++ {
		ty := float64(y) / float64(h)
		for x := 0; x < w; x++ {
			cov := roundedCoverage(x, y, w, h, rad)
			if cov <= 0 {
				continue
			}
			t := float64(x) / float64(w)
			r, g, bl := lerp(float64(a.R()), float64(b.R()), t), lerp(float64(a.G()), float64(b.G()), t), lerp(float64(a.B()), float64(b.B()), t)
			sh := 0.18 * (1 - ty*2) // lighter on top, darker at the bottom
			if sh > 0 {
				r, g, bl = lerp(r, 255, sh), lerp(g, 255, sh), lerp(bl, 255, sh)
			} else {
				r, g, bl = lerp(r, 0, -sh*0.6), lerp(g, 0, -sh*0.6), lerp(bl, 0, -sh*0.6)
			}
			img.SetNRGBA(x, y, color.NRGBA{uint8(r), uint8(g), uint8(bl), uint8(255 * cov)})
		}
	}
	bm, err := walk.NewBitmapFromImageForDPI(img, 96)
	if err != nil {
		return nil
	}
	pillCache[k] = bm
	pillOrder = append(pillOrder, k)
	if len(pillOrder) > 24 {
		old := pillOrder[0]
		pillOrder = pillOrder[1:]
		if o := pillCache[old]; o != nil {
			o.Dispose()
		}
		delete(pillCache, old)
	}
	return bm
}
