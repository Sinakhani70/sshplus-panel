package main

import (
	"errors"
	"image"
	"os"
	"time"
	"unsafe"

	"github.com/lxn/walk"
	"github.com/lxn/win"
)

// captureScreen grabs every monitor (the virtual screen) as an image.
func captureScreen() (image.Image, error) {
	x := int(win.GetSystemMetrics(win.SM_XVIRTUALSCREEN))
	y := int(win.GetSystemMetrics(win.SM_YVIRTUALSCREEN))
	w := int(win.GetSystemMetrics(win.SM_CXVIRTUALSCREEN))
	h := int(win.GetSystemMetrics(win.SM_CYVIRTUALSCREEN))
	if w <= 0 || h <= 0 {
		w, h = int(win.GetSystemMetrics(win.SM_CXSCREEN)), int(win.GetSystemMetrics(win.SM_CYSCREEN))
		x, y = 0, 0
	}
	sdc := win.GetDC(0)
	if sdc == 0 {
		return nil, errors.New("cannot read the screen")
	}
	defer win.ReleaseDC(0, sdc)
	mdc := win.CreateCompatibleDC(sdc)
	defer win.DeleteDC(mdc)
	bmp := win.CreateCompatibleBitmap(sdc, int32(w), int32(h))
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mdc, win.HGDIOBJ(bmp))
	defer win.SelectObject(mdc, old)
	if !win.BitBlt(mdc, 0, 0, int32(w), int32(h), sdc, int32(x), int32(y), win.SRCCOPY|win.CAPTUREBLT) {
		return nil, errors.New("screen capture failed")
	}
	var bi win.BITMAPINFO
	bi.BmiHeader.BiSize = uint32(unsafe.Sizeof(bi.BmiHeader))
	bi.BmiHeader.BiWidth = int32(w)
	bi.BmiHeader.BiHeight = -int32(h) // top-down
	bi.BmiHeader.BiPlanes = 1
	bi.BmiHeader.BiBitCount = 32
	bi.BmiHeader.BiCompression = win.BI_RGB
	pix := make([]byte, w*h*4)
	if win.GetDIBits(mdc, bmp, 0, uint32(h), &pix[0], &bi, win.DIB_RGB_COLORS) == 0 {
		return nil, errors.New("screen capture failed")
	}
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for i := 0; i+3 < len(pix); i += 4 { // BGRA -> RGBA
		img.Pix[i], img.Pix[i+1], img.Pix[i+2], img.Pix[i+3] = pix[i+2], pix[i+1], pix[i], 255
	}
	return img, nil
}

// scanQR reads an account QR code from the screen (show it in the panel, a chat or a photo
// next to the app), or from a saved image, and imports it like pasted text.
func (g *gui) scanQR() {
	if walk.MsgBox(g.mw, appName, "Show the QR code on the screen (the panel page, a chat, an image viewer) and press OK.\r\nCK Client will hide for a moment and look for the code on all monitors.\r\n\r\nCancel = choose a saved image instead.", walk.MsgBoxOKCancel|walk.MsgBoxIconInformation) == walk.DlgCmdCancel {
		g.scanQRFile()
		return
	}
	g.mw.SetVisible(false)
	go func() {
		time.Sleep(450 * time.Millisecond) // let the window disappear before the capture
		img, err := captureScreen()
		text := ""
		if err == nil {
			text, err = decodeQR(img)
		}
		g.mw.Synchronize(func() {
			g.mw.SetVisible(true)
			g.mw.Activate()
			if err != nil || text == "" {
				if walk.MsgBox(g.mw, appName, "No QR code was found on the screen.\r\nMake it bigger and fully visible, or choose a saved image of it.\r\n\r\nChoose an image now?", walk.MsgBoxYesNo|walk.MsgBoxIconQuestion) == walk.DlgCmdYes {
					g.scanQRFile()
				}
				return
			}
			g.importText(text)
		})
	}()
}

// scanQRFile decodes a QR code from a saved PNG / JPEG / GIF image.
func (g *gui) scanQRFile() {
	dlg := &walk.FileDialog{Title: "Choose an image with the QR code", Filter: "Images (*.png;*.jpg;*.jpeg;*.gif)|*.png;*.jpg;*.jpeg;*.gif|All files (*.*)|*.*"}
	if ok, err := dlg.ShowOpen(g.mw); err != nil || !ok {
		return
	}
	f, err := os.Open(dlg.FilePath)
	if err != nil {
		walk.MsgBox(g.mw, appName, err.Error(), walk.MsgBoxIconWarning)
		return
	}
	defer f.Close()
	text, err := decodeQRFile(f)
	if err != nil {
		walk.MsgBox(g.mw, appName, "No QR code found in that image ("+err.Error()+").", walk.MsgBoxIconWarning)
		return
	}
	g.importText(text)
}
