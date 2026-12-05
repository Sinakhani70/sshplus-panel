package main

import (
	"errors"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"

	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/qrcode"
)

// decodeQR returns the text of the first QR code found in img. A QR code that is small on a big
// picture (a whole screen) is looked for in the full image first and then in overlapping tiles.
func decodeQR(img image.Image) (string, error) {
	hints := map[gozxing.DecodeHintType]interface{}{gozxing.DecodeHintType_TRY_HARDER: true}
	try := func(im image.Image) (string, bool) {
		bmp, err := gozxing.NewBinaryBitmapFromImage(im)
		if err != nil {
			return "", false
		}
		res, err := qrcode.NewQRCodeReader().Decode(bmp, hints)
		if err != nil || res.GetText() == "" {
			return "", false
		}
		return res.GetText(), true
	}
	if t, ok := try(img); ok {
		return t, nil
	}
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	if w >= 600 && h >= 600 {
		tw, th := w*3/5, h*3/5
		type sub interface {
			SubImage(r image.Rectangle) image.Image
		}
		if s, ok := img.(sub); ok {
			for _, oy := range []int{0, h - th} {
				for _, ox := range []int{0, w - tw} {
					r := image.Rect(b.Min.X+ox, b.Min.Y+oy, b.Min.X+ox+tw, b.Min.Y+oy+th)
					if t, ok := try(s.SubImage(r)); ok {
						return t, nil
					}
				}
			}
		}
	}
	return "", errors.New("no QR code found")
}

// decodeQRFile reads a PNG / JPEG / GIF image and decodes the QR code in it.
func decodeQRFile(r io.Reader) (string, error) {
	img, _, err := image.Decode(io.LimitReader(r, 32<<20))
	if err != nil {
		return "", err
	}
	return decodeQR(img)
}
