package snell

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"encoding/binary"
	"io"
	"net"
	"testing"
	"time"

	"golang.org/x/crypto/argon2"
)

// This file checks the bytes the v4/v5 client really puts on the wire against
// the rules of the record layer, with a decoder written independently of
// record.go (standard library + Argon2 only), so a mistake in the client's
// framing cannot hide behind a matching mistake in its own reader:
//
//	salt(16) | per frame: AES-128-GCM(header, 7 bytes: 4,0,0,padLen u16,payLen u16)
//	         | padding | AES-128-GCM(payload), nonce = 12-byte little-endian counter shared
//	by header and payload, key = Argon2id(psk, salt, 3, 8 KiB, 1)[:16], every 2nd byte
//	of the padding swapped with the start of the payload ciphertext, first frame padded
//	with 256..511 bytes.

type wireFrame struct {
	hdr     [7]byte
	padLen  int
	payload []byte
}

func decodeWire(t *testing.T, psk string, data []byte) []wireFrame {
	t.Helper()
	if len(data) < 16 {
		t.Fatalf("only %d bytes on the wire", len(data))
	}
	salt, off := data[:16], 16
	blk, _ := aes.NewCipher(argon2.IDKey([]byte(psk), salt, 3, 8, 1, 32)[:16])
	gcm, _ := cipher.NewGCM(blk)
	var nonce [12]byte
	inc := func() {
		for i := range nonce {
			nonce[i]++
			if nonce[i] != 0 {
				return
			}
		}
	}
	var out []wireFrame
	for off < len(data) {
		if len(data)-off < 23 {
			t.Fatalf("truncated frame header at %d", off)
		}
		h, err := gcm.Open(nil, nonce[:], data[off:off+23], nil)
		if err != nil {
			t.Fatalf("frame %d: header does not decrypt: %v", len(out), err)
		}
		inc()
		off += 23
		var f wireFrame
		copy(f.hdr[:], h)
		f.padLen = int(binary.BigEndian.Uint16(h[3:5]))
		pay := int(binary.BigEndian.Uint16(h[5:7]))
		if pay == 0 {
			out = append(out, f)
			continue
		}
		body := append([]byte(nil), data[off:off+f.padLen+pay+16]...)
		off += f.padLen + pay + 16
		pad, ct := body[:f.padLen], body[f.padLen:]
		for i := 0; i < len(pad) && i < len(ct); i += 2 { // undo the byte swap
			pad[i], ct[i] = ct[i], pad[i]
		}
		f.payload, err = gcm.Open(nil, nonce[:], ct, nil)
		if err != nil {
			t.Fatalf("frame %d: payload does not decrypt: %v", len(out), err)
		}
		inc()
		out = append(out, f)
	}
	return out
}

// tap returns the server end of a pipe and a function that collects everything
// the client writes until the line has been idle for a moment.
func tap() (client, server net.Conn, collect func() []byte) {
	client, server = net.Pipe()
	done := make(chan []byte, 1)
	go func() {
		var all []byte
		buf := make([]byte, 4096)
		for {
			server.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
			n, err := server.Read(buf)
			all = append(all, buf[:n]...)
			if err != nil {
				done <- all
				return
			}
		}
	}()
	return client, server, func() []byte { return <-done }
}

func TestFirstFlightMatchesTheRecordLayerSpec(t *testing.T) {
	const psk = "0123456789abcdef"
	want := []byte{1, 1, 0, 7, '1', '.', '1', '.', '1', '.', '1', 0x01, 0xbb} // version, connect, no client id, host, port 443
	for _, ver := range []int{4, 5} {
		client, server, collect := tap()
		cfg := &Config{PSK: psk, Version: ver}
		if _, err := cfg.ConnectOver(client, "1.1.1.1:443"); err != nil {
			t.Fatal(err)
		}
		fr := decodeWire(t, psk, collect())
		server.Close()
		if len(fr) != 1 {
			t.Fatalf("v%d: the request must be one frame, got %d", ver, len(fr))
		}
		f := fr[0]
		if f.hdr[0] != 4 || f.hdr[1] != 0 || f.hdr[2] != 0 {
			t.Errorf("v%d: header %x, want 04 00 00 ...", ver, f.hdr)
		}
		if f.padLen < 256 || f.padLen > 511 {
			t.Errorf("v%d: initial padding %d, want 256..511", ver, f.padLen)
		}
		if !bytes.Equal(f.payload, want) {
			t.Errorf("v%d: request % x, want % x", ver, f.payload, want)
		}
	}
}

func TestLaterFramesCarryNoPadding(t *testing.T) {
	const psk = "0123456789abcdef"
	client, server, collect := tap()
	cfg := &Config{PSK: psk, Version: 5}
	c, err := cfg.ConnectOver(client, "10.0.0.1:80")
	if err != nil {
		t.Fatal(err)
	}
	msg := bytes.Repeat([]byte("0123456789"), 1500) // 15 KB, several frames
	go c.Write(msg)
	fr := decodeWire(t, psk, collect())
	server.Close()
	if len(fr) < 3 {
		t.Fatalf("expected several frames, got %d", len(fr))
	}
	var got []byte
	for i, f := range fr {
		if i > 0 && f.padLen != 0 {
			t.Errorf("frame %d has padding %d (only the first frame is padded)", i, f.padLen)
		}
		if len(f.payload) > 0x3FFF {
			t.Errorf("frame %d payload %d > 0x3FFF", i, len(f.payload))
		}
		got = append(got, f.payload...)
	}
	req := 1 + 1 + 1 + 1 + len("10.0.0.1") + 2
	if !bytes.Equal(got[req:], msg) {
		t.Errorf("payload bytes differ after the request header")
	}
}

func TestUDPSessionStartIsPaddedLikeTheTCPRequest(t *testing.T) {
	const psk = "0123456789abcdef"
	client, server, collect := tap()
	cfg := &Config{PSK: psk, Version: 5}
	go cfg.UDPOver(client) // writes the session header, then waits for the server's reply
	fr := decodeWire(t, psk, collect())
	server.Close()
	if len(fr) != 1 || !bytes.Equal(fr[0].payload, []byte{1, 6, 0}) || fr[0].padLen < 256 || fr[0].padLen > 511 {
		t.Fatalf("UDP start: %+v", fr)
	}
}

// the same pipe-based check for the v3 control: its first flight is a plain AEAD chunk stream
func TestV3FirstFlightIsAChunkStream(t *testing.T) {
	const psk = "0123456789abcdef"
	client, server, collect := tap()
	cfg := &Config{PSK: psk, Version: 3}
	if _, err := cfg.ConnectOver(client, "1.1.1.1:443"); err != nil {
		t.Fatal(err)
	}
	data := collect()
	server.Close()
	salt := data[:16]
	blk, _ := aes.NewCipher(argon2.IDKey([]byte(psk), salt, 3, 8, 1, 32)[:16])
	gcm, _ := cipher.NewGCM(blk)
	var nonce [12]byte
	lenCT := data[16 : 16+2+16]
	l, err := gcm.Open(nil, nonce[:], lenCT, nil)
	if err != nil {
		t.Fatalf("v3 length chunk: %v", err)
	}
	nonce[0]++
	n := int(binary.BigEndian.Uint16(l))
	pay, err := gcm.Open(nil, nonce[:], data[16+18:16+18+n+16], nil)
	if err != nil || !bytes.Equal(pay, []byte{1, 1, 0, 7, '1', '.', '1', '.', '1', '.', '1', 0x01, 0xbb}) {
		t.Fatalf("v3 request: %x %v", pay, err)
	}
	_ = io.EOF
}
