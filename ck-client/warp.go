package main

import (
	"image"
	"image/color"
	"math"
)

// turn rotates the picture about its vertical axis by deg degrees (perspective warp, bilinear).
func turn(src *image.NRGBA, deg float64) *image.NRGBA {
	w, h := src.Bounds().Dx(), src.Bounds().Dy()
	th := deg * math.Pi / 180
	sin, cos := math.Sin(th), math.Cos(th)
	dist := float64(w) * 2.4 // distance of the viewer
	out := image.NewNRGBA(image.Rect(0, 0, w, h))
	hw, hh := float64(w)/2, float64(h)/2
	for Y := 0; Y < h; Y++ {
		fy := float64(Y) + 0.5 - hh
		for X := 0; X < w; X++ {
			fx := float64(X) + 0.5 - hw
			den := dist*cos - fx*sin
			if den <= 1e-6 {
				continue
			}
			x := fx * dist / den
			s := dist / (dist + x*sin)
			y := fy / s
			u, v := x+hw-0.5, y+hh-0.5
			if u < 0 || v < 0 || u > float64(w-1) || v > float64(h-1) {
				continue
			}
			out.SetNRGBA(X, Y, bilinear(src, u, v))
		}
	}
	return out
}

func bilinear(m *image.NRGBA, u, v float64) color.NRGBA {
	x0, y0 := int(u), int(v)
	x1, y1 := min(x0+1, m.Bounds().Dx()-1), min(y0+1, m.Bounds().Dy()-1)
	fx, fy := u-float64(x0), v-float64(y0)
	p := func(x, y int) [4]float64 {
		c := m.NRGBAAt(x, y)
		a := float64(c.A) / 255
		return [4]float64{float64(c.R) * a, float64(c.G) * a, float64(c.B) * a, a}
	}
	a, b, c, d := p(x0, y0), p(x1, y0), p(x0, y1), p(x1, y1)
	var r [4]float64
	for i := range r {
		r[i] = (a[i]*(1-fx)+b[i]*fx)*(1-fy) + (c[i]*(1-fx)+d[i]*fx)*fy
	}
	if r[3] <= 0.001 {
		return color.NRGBA{}
	}
	return color.NRGBA{uint8(r[0] / r[3]), uint8(r[1] / r[3]), uint8(r[2] / r[3]), uint8(r[3] * 255)}
}
