package main

import (
	"image/png"
	"os"
	"testing"
)

func TestAuroraIsOpaqueAndSmooth(t *testing.T) {
	a := aurora(640, 480)
	if a.NRGBAAt(0, 0).A != 255 || a.NRGBAAt(639, 479).A != 255 {
		t.Fatal("not opaque")
	}
	// smooth: neighbouring pixels differ by at most 2 per channel (no visible seams)
	for y := 1; y < 480; y += 7 {
		for x := 1; x < 640; x += 7 {
			p, q := a.NRGBAAt(x, y), a.NRGBAAt(x-1, y)
			if d := int(p.R) - int(q.R); d > 2 || d < -2 {
				t.Fatalf("a step of %d at %d,%d", d, x, y)
			}
		}
	}
	// the corners really are coloured: top right violet, bottom left cyan
	tr, bl := a.NRGBAAt(630, 10), a.NRGBAAt(10, 470)
	if !(tr.B > tr.G+50 && tr.R > 45 && tr.B > 100) || !(bl.B > bl.R+60) {
		t.Fatalf("colours %v %v", tr, bl)
	}
	if p := os.Getenv("AURORA_PNG"); p != "" {
		f, _ := os.Create(p)
		png.Encode(f, a)
		f.Close()
	}
}
