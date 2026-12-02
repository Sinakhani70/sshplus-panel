package main

import (
	"image"
	"sync"
	"time"

	"github.com/lxn/walk"
	"github.com/lxn/win"
)

// The window backdrop (see aurora.go) behind every control. Win32 child windows cannot be transparent,
// so each one cuts its own piece out of the same picture: containers get a brush made of their piece
// (rebuilt after a resize), and the hand-painted widgets draw their piece themselves.

var theGUI *gui

type bdBox struct {
	w  walk.Window
	bm *walk.Bitmap
	br *walk.BitmapBrush
}

type backdropState struct {
	mu    sync.Mutex
	img   *image.NRGBA
	bm    *walk.Bitmap
	boxes []*bdBox
	timer *time.Timer
}

// bdReg registers a container whose background is the backdrop.
func (g *gui) bdReg(w walk.Window) {
	g.bd.mu.Lock()
	g.bd.boxes = append(g.bd.boxes, &bdBox{w: w})
	g.bd.mu.Unlock()
}

// originIn returns the position of w inside the main window's client area, in pixels.
func originIn(g *gui, w walk.Window) (int, int) {
	var p, o win.POINT
	win.ClientToScreen(w.Handle(), &p)
	win.ClientToScreen(g.mw.Handle(), &o)
	return int(p.X - o.X), int(p.Y - o.Y)
}

// backdropFill paints the piece of the backdrop that lies behind r of widget w.
func backdropFill(c *walk.Canvas, w walk.Window, r walk.Rectangle) {
	g := theGUI
	if g == nil || g.bd.bm == nil {
		c.FillRectanglePixels(brush(cBG), r)
		return
	}
	g.bd.mu.Lock()
	bm := g.bd.bm
	g.bd.mu.Unlock()
	ox, oy := originIn(g, w)
	bw, bh := bm.Size().Width, bm.Size().Height
	src := walk.Rectangle{X: ox + r.X, Y: oy + r.Y, Width: r.Width, Height: r.Height}
	if src.X < 0 || src.Y < 0 || src.X+src.Width > bw || src.Y+src.Height > bh {
		c.FillRectanglePixels(brush(cBG), r)
		return
	}
	c.DrawBitmapPartWithOpacityPixels(bm, r, src, 255)
}

// refreshBackdrop renders the backdrop for the current window size and gives every registered
// container its piece. Called after the first layout and (debounced) after a resize.
func (g *gui) refreshBackdrop() {
	cb := g.mw.ClientBoundsPixels()
	if cb.Width < 50 || cb.Height < 50 {
		return
	}
	img := aurora(cb.Width, cb.Height)
	nbm, err := walk.NewBitmapFromImageForDPI(img, 96)
	if err != nil {
		return
	}
	g.bd.mu.Lock()
	oldBm := g.bd.bm
	g.bd.img, g.bd.bm = img, nbm
	boxes := append([]*bdBox(nil), g.bd.boxes...)
	g.bd.mu.Unlock()
	for _, b := range boxes {
		r := b.w.ClientBoundsPixels()
		ox, oy := originIn(g, b.w)
		sub := image.Rect(ox, oy, ox+r.Width, oy+r.Height).Intersect(img.Bounds())
		if sub.Empty() || sub.Dx() != r.Width || sub.Dy() != r.Height {
			continue
		}
		crop := image.NewNRGBA(image.Rect(0, 0, r.Width, r.Height))
		for y := 0; y < r.Height; y++ {
			copy(crop.Pix[y*crop.Stride:y*crop.Stride+r.Width*4], img.Pix[(sub.Min.Y+y)*img.Stride+sub.Min.X*4:])
		}
		cbm, err := walk.NewBitmapFromImageForDPI(crop, 96)
		if err != nil {
			continue
		}
		br, err := walk.NewBitmapBrush(cbm)
		if err != nil {
			cbm.Dispose()
			continue
		}
		b.w.SetBackground(br)
		if b.br != nil {
			b.br.Dispose()
		}
		if b.bm != nil {
			b.bm.Dispose()
		}
		b.bm, b.br = cbm, br
	}
	if oldBm != nil {
		oldBm.Dispose()
	}
	g.mw.Invalidate()
}

// scheduleBackdrop rebuilds the backdrop 150 ms after the last size change.
func (g *gui) scheduleBackdrop() {
	g.bd.mu.Lock()
	defer g.bd.mu.Unlock()
	if g.bd.timer != nil {
		g.bd.timer.Stop()
	}
	g.bd.timer = time.AfterFunc(150*time.Millisecond, func() { g.mw.Synchronize(g.refreshBackdrop) })
}
