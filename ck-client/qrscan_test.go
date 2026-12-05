package main

import (
	"bytes"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"testing"

	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/qrcode"
)

func qrImage(t *testing.T, text string, size int) image.Image {
	t.Helper()
	m, err := qrcode.NewQRCodeWriter().Encode(text, gozxing.BarcodeFormat_QR_CODE, size, size, nil)
	if err != nil {
		t.Fatal(err)
	}
	img := image.NewRGBA(image.Rect(0, 0, size, size))
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			c := color.RGBA{255, 255, 255, 255}
			if m.Get(x, y) {
				c = color.RGBA{0, 0, 0, 255}
			}
			img.Set(x, y, c)
		}
	}
	return img
}

func TestDecodeQR(t *testing.T) {
	link := "ssh://user:pass@example.com:22#test"
	got, err := decodeQR(qrImage(t, link, 300))
	if err != nil || got != link {
		t.Fatalf("got %q, %v", got, err)
	}
	// a small code in a big "screen" with a busy background is found in the tiles
	screen := image.NewRGBA(image.Rect(0, 0, 1920, 1080))
	draw.Draw(screen, screen.Bounds(), image.NewUniform(color.RGBA{230, 230, 235, 255}), image.Point{}, draw.Src)
	qr := qrImage(t, link, 220)
	draw.Draw(screen, image.Rect(1500, 700, 1720, 920), qr, image.Point{}, draw.Src)
	if got, err := decodeQR(screen); err != nil || got != link {
		t.Fatalf("screen: got %q, %v", got, err)
	}
	var buf bytes.Buffer
	_ = png.Encode(&buf, qrImage(t, "vless://x@h:443?security=tls#n", 260))
	if got, err := decodeQRFile(&buf); err != nil || got != "vless://x@h:443?security=tls#n" {
		t.Fatalf("file: got %q, %v", got, err)
	}
	if _, err := decodeQR(image.NewRGBA(image.Rect(0, 0, 200, 200))); err == nil {
		t.Fatal("empty image should fail")
	}
}
