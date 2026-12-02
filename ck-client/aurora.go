package main

import (
	"image"
	"image/color"
	"math"
)

// aurora renders the window backdrop: a deep navy base with three soft light fields (violet at the
// top right, cyan at the bottom left, a little pink in the middle). Smooth on purpose, so that the
// controls that cut a piece out of it (labels, toolbars) never show a visible seam.
func aurora(w, h int) *image.NRGBA {
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	type light struct {
		x, y, r float64 // centre (fraction of the size) and radius (fraction of the diagonal)
		c       [3]float64
		a       float64
	}
	diag := math.Hypot(float64(w), float64(h))
	lights := []light{
		{0.92, 0.04, 0.62, [3]float64{139, 92, 246}, 0.46},
		{0.04, 0.98, 0.58, [3]float64{6, 182, 212}, 0.40},
		{0.64, 0.62, 0.38, [3]float64{236, 72, 153}, 0.15},
		{0.30, 0.10, 0.30, [3]float64{56, 189, 248}, 0.10},
	}
	for y := 0; y < h; y++ {
		ty := float64(y) / float64(h)
		for x := 0; x < w; x++ {
			// base: from #0b1120 (top) to #070b16 (bottom)
			r, g, b := lerp(13, 7, ty), lerp(20, 11, ty), lerp(36, 22, ty)
			for _, l := range lights {
				d := math.Hypot(float64(x)-l.x*float64(w), float64(y)-l.y*float64(h)) / (l.r * diag)
				if d >= 1 {
					continue
				}
				k := math.Pow(1-d, 2.1) * l.a
				r, g, b = lerp(r, l.c[0], k), lerp(g, l.c[1], k), lerp(b, l.c[2], k)
			}
			img.SetNRGBA(x, y, color.NRGBA{uint8(r), uint8(g), uint8(b), 255})
		}
	}
	return img
}

func lerp(a, b, t float64) float64 { return a + (b-a)*t }
