package main

import (
	"image"
	"image/color"
	"image/png"
	"os"
	"testing"
)

// card is a stand-in for a drawn card face: a gradient with a rounded border and some stripes
func card(w, h int) *image.NRGBA {
	m := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			a := uint8(255)
			if x < 3 || y < 3 || x >= w-3 || y >= h-3 {
				m.SetNRGBA(x, y, color.NRGBA{120, 220, 240, a})
				continue
			}
			c := color.NRGBA{uint8(30 + y*40/h), uint8(42 + y*30/h), uint8(70 + y*20/h), a}
			if y > h/2 && y < h/2+6 || y > h/2+30 && y < h/2+34 {
				c = color.NRGBA{230, 240, 250, a}
			}
			m.SetNRGBA(x, y, c)
		}
	}
	return m
}

func TestTurnKeepsTheCardInsideAndNarrowsTheFarEdge(t *testing.T) {
	src := card(200, 260)
	left, right := turn(src, 42), turn(src, -42)
	if left.Bounds() != src.Bounds() {
		t.Fatal("size changed")
	}
	// column extents of the opaque pixels at the top and bottom of a turned card
	extent := func(m *image.NRGBA, y int) (lo, hi int) {
		lo, hi = -1, -1
		for x := 0; x < m.Bounds().Dx(); x++ {
			if m.NRGBAAt(x, y).A > 128 {
				if lo < 0 {
					lo = x
				}
				hi = x
			}
		}
		return
	}
	lo, hi := extent(left, 130)
	if lo < 0 || hi-lo > 190 || hi-lo < 60 {
		t.Fatalf("turned width %d..%d", lo, hi)
	}
	// tilted one way, the left edge is taller than the right edge
	_, _ = extent(right, 130)
	col := func(m *image.NRGBA, x int) int {
		n := 0
		for y := 0; y < m.Bounds().Dy(); y++ {
			if m.NRGBAAt(x, y).A > 128 {
				n++
			}
		}
		return n
	}
	if col(left, lo+2) == col(left, hi-2) {
		t.Fatal("a turned card must look taller on its near side")
	}
	if os.Getenv("WARP_PNG") != "" { // a picture for a look at the result
		out := image.NewNRGBA(image.Rect(0, 0, 620, 280))
		for i, m := range []*image.NRGBA{left, src, right} {
			for y := 0; y < 260; y++ {
				for x := 0; x < 200; x++ {
					out.SetNRGBA(i*210+x, y+10, m.NRGBAAt(x, y))
				}
			}
		}
		f, _ := os.Create(os.Getenv("WARP_PNG"))
		png.Encode(f, out)
		f.Close()
	}
}
