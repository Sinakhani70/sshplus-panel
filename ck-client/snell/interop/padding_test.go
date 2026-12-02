package interop

import (
	"crypto/aes"
	"crypto/cipher"
	"encoding/binary"
	"math/bits"
	"net"
	"testing"
	"time"

	"ckclient/snell"
	mh "github.com/metacubex/mihomo/transport/snell"
	"golang.org/x/crypto/argon2"
)

// The reference client does not pad with uniform random bytes: padding is 1-heavy (about 64 %
// ones) when the payload ciphertext has few 1-bits and 0-heavy (about 29 %) otherwise. These
// numbers were measured from its output (400 first flights), then our client was made to
// produce the same shape. This test keeps both populations in the same two bands.

func firstFlight(t *testing.T, write func(c net.Conn)) []byte {
	a, b := net.Pipe()
	ch := make(chan []byte, 1)
	go func() {
		var all []byte
		buf := make([]byte, 4096)
		b.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
		for {
			n, err := b.Read(buf)
			all = append(all, buf[:n]...)
			if err != nil {
				break
			}
		}
		ch <- all
	}()
	write(a)
	a.Close()
	return <-ch
}

func ratio(b []byte) float64 {
	o := 0
	for _, x := range b {
		o += bits.OnesCount8(x)
	}
	return float64(o) / float64(8*len(b))
}

// padAndPayloadCT splits the single first frame and undoes the "every 2nd byte" swap.
func padAndPayloadCT(t *testing.T, raw []byte) (pad, ct []byte) {
	blk, _ := aes.NewCipher(argon2.IDKey([]byte(psk), raw[:16], 3, 8, 1, 32)[:16])
	g, _ := cipher.NewGCM(blk)
	var n [12]byte
	h, err := g.Open(nil, n[:], raw[16:39], nil)
	if err != nil {
		t.Fatal(err)
	}
	pl, pay := int(binary.BigEndian.Uint16(h[3:5])), int(binary.BigEndian.Uint16(h[5:7]))
	pad = append([]byte{}, raw[39:39+pl]...)
	ct = append([]byte{}, raw[39+pl:39+pl+pay+16]...)
	for i := 0; i < len(pad) && i < len(ct); i += 2 {
		pad[i], ct[i] = ct[i], pad[i]
	}
	return
}

func TestPaddingShapeMatchesReference(t *testing.T) {
	for name, write := range map[string]func(net.Conn){
		"reference": func(c net.Conn) { mh.WriteHeader(mh.StreamConn(c, []byte(psk), 4), "example.com", 443, 4, false, nil) },
		"ours":      func(c net.Conn) { (&snell.Config{PSK: psk, Version: 5}).ConnectOver(c, "example.com:443") },
	} {
		high, low := 0, 0
		for i := 0; i < 200; i++ {
			pad, ct := padAndPayloadCT(t, firstFlight(t, write))
			r, cr := ratio(pad), ratio(ct)
			switch {
			case r > 0.60 && r < 0.68:
				high++
				if cr > 0.54 {
					t.Fatalf("%s: 1-heavy padding after a 1-heavy payload (%.3f)", name, cr)
				}
			case r > 0.24 && r < 0.34:
				low++
				if cr < 0.49 {
					t.Fatalf("%s: 0-heavy padding after a 0-heavy payload (%.3f)", name, cr)
				}
			default:
				t.Fatalf("%s: padding with %.3f ones is in neither band", name, r)
			}
		}
		if high < 100 || low < 20 {
			t.Fatalf("%s: bands %d/%d", name, high, low)
		}
	}
}
