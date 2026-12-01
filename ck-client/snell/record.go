// Package snell is a client for Surge's Snell proxy protocol (the record layer
// used by v4 clients, which v5 servers also accept), written from the protocol's
// observable behaviour. It provides TCP streams and UDP-over-TCP flows.
package snell

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"io"
	"math/big"
	"net"
	"sync"
	"time"

	"golang.org/x/crypto/argon2"
)

const (
	saltSize   = 16
	nonceSize  = 12
	hdrPlain   = 7
	hdrCipher  = hdrPlain + 16
	frameSize  = 1460
	maxChunk   = 0x3FFF
	padMin     = 0x100
	padSpan    = 0x100
	recVersion = 4
)

var (
	errZeroChunk = errors.New("snell: end of stream")
	errBadFrame  = errors.New("snell: invalid frame")
)

// key = Argon2id(psk, salt, time 3, memory 8 KiB, 1 thread) -> AES-128-GCM
func newAEAD(psk, salt []byte) (cipher.AEAD, error) {
	k := argon2.IDKey(psk, salt, 3, 8, 1, 32)[:16]
	b, err := aes.NewCipher(k)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(b)
}

func incNonce(n []byte) {
	for i := range n {
		n[i]++
		if n[i] != 0 {
			return
		}
	}
}

// swapEvery2 exchanges every second byte of the padding with the start of the
// payload ciphertext; it is its own inverse.
func swapEvery2(pad, payload []byte) {
	n := len(pad)
	if len(payload) < n {
		n = len(payload)
	}
	for i := 0; i < n; i += 2 {
		pad[i], payload[i] = payload[i], pad[i]
	}
}

func randInt(max int) int {
	n, err := rand.Int(rand.Reader, big.NewInt(int64(max)))
	if err != nil {
		return 0
	}
	return int(n.Int64())
}

// recConn is the Snell record layer on top of a byte stream. Each direction
// starts with a random 16-byte salt; every record is
//
//	AEAD(header: ver=4,0,0,padLen u16,payLen u16) | padding | AEAD(payload)
//
// with a per-direction little-endian counter nonce shared by header and payload.
type recConn struct {
	net.Conn
	psk []byte

	rmu   sync.Mutex
	raead cipher.AEAD
	rnon  [nonceSize]byte
	rbuf  []byte

	wmu   sync.Mutex
	waead cipher.AEAD
	wnon  [nonceSize]byte
	salt  [saltSize]byte
	sent  bool
	pad0  int       // padding of the very first record
	limit int       // current payload limit
	lastW time.Time // last write, for the idle reset of the limit
}

func newRecConn(c net.Conn, psk []byte) *recConn { return &recConn{Conn: c, psk: psk} }

func (c *recConn) initReader() error {
	var salt [saltSize]byte
	if _, err := io.ReadFull(c.Conn, salt[:]); err != nil {
		return err
	}
	a, err := newAEAD(c.psk, salt[:])
	if err != nil {
		return err
	}
	c.raead = a
	return nil
}

func (c *recConn) initWriter() error {
	if _, err := io.ReadFull(rand.Reader, c.salt[:]); err != nil {
		return err
	}
	a, err := newAEAD(c.psk, c.salt[:])
	if err != nil {
		return err
	}
	c.waead = a
	c.pad0 = padMin + randInt(padSpan)
	return nil
}

// readRecord returns the payload of the next record (errZeroChunk = peer's end signal).
func (c *recConn) readRecord() ([]byte, error) {
	if c.raead == nil {
		if err := c.initReader(); err != nil {
			return nil, err
		}
	}
	hc := make([]byte, hdrCipher)
	if _, err := io.ReadFull(c.Conn, hc); err != nil {
		return nil, err
	}
	h, err := c.raead.Open(hc[:0], c.rnon[:], hc, nil)
	incNonce(c.rnon[:])
	if err != nil {
		return nil, err
	}
	if len(h) != hdrPlain || h[0] != recVersion {
		return nil, errBadFrame
	}
	padLen := int(binary.BigEndian.Uint16(h[3:5]))
	payLen := int(binary.BigEndian.Uint16(h[5:7]))
	if payLen == 0 {
		if padLen != 0 {
			return nil, errBadFrame
		}
		return nil, errZeroChunk
	}
	if payLen > maxChunk || padLen > maxChunk {
		return nil, errBadFrame
	}
	body := make([]byte, padLen+payLen+c.raead.Overhead())
	if _, err := io.ReadFull(c.Conn, body); err != nil {
		return nil, err
	}
	if padLen > 0 {
		swapEvery2(body[:padLen], body[padLen:])
	}
	ct := body[padLen:]
	pt, err := c.raead.Open(ct[:0], c.rnon[:], ct, nil)
	incNonce(c.rnon[:])
	return pt, err
}

func (c *recConn) Read(b []byte) (int, error) {
	c.rmu.Lock()
	defer c.rmu.Unlock()
	if len(c.rbuf) == 0 {
		p, err := c.readRecord()
		if err != nil {
			if err == errZeroChunk {
				return 0, io.EOF
			}
			return 0, err
		}
		c.rbuf = p
	}
	n := copy(b, c.rbuf)
	c.rbuf = c.rbuf[n:]
	return n, nil
}

// readPacket returns exactly one record's payload (UDP datagram boundaries).
func (c *recConn) readPacket() ([]byte, error) {
	c.rmu.Lock()
	defer c.rmu.Unlock()
	if len(c.rbuf) > 0 {
		p := c.rbuf
		c.rbuf = nil
		return p, nil
	}
	p, err := c.readRecord()
	if err == errZeroChunk {
		return nil, io.EOF
	}
	return p, err
}

func (c *recConn) nextLimit() int {
	now := time.Now()
	var l int
	switch {
	case c.lastW.IsZero():
		l = frameSize - 55 - c.pad0
	case now.Sub(c.lastW) > 30*time.Second:
		l = frameSize - 39
	default:
		l = c.limit
	}
	c.lastW = now
	if l <= maxChunk-1 {
		next := l + frameSize - 39
		if next > maxChunk {
			next = maxChunk
		}
		c.limit = next
	} else {
		c.limit = maxChunk
	}
	return l
}

// writeRecord must be called with wmu held.
func (c *recConn) writeRecord(payload []byte, padLen int) error {
	if c.waead == nil {
		if err := c.initWriter(); err != nil {
			return err
		}
	}
	if len(payload) > maxChunk || padLen > maxChunk || (len(payload) == 0 && padLen != 0) {
		return errBadFrame
	}
	h := make([]byte, hdrPlain)
	h[0] = recVersion
	binary.BigEndian.PutUint16(h[3:5], uint16(padLen))
	binary.BigEndian.PutUint16(h[5:7], uint16(len(payload)))
	hc := c.waead.Seal(nil, c.wnon[:], h, nil)
	incNonce(c.wnon[:])
	var pc []byte
	if len(payload) > 0 {
		pc = c.waead.Seal(nil, c.wnon[:], payload, nil)
		incNonce(c.wnon[:])
	}
	out := make([]byte, 0, saltSize+len(hc)+padLen+len(pc))
	if !c.sent {
		out = append(out, c.salt[:]...)
		c.sent = true
	}
	out = append(out, hc...)
	if padLen > 0 {
		pad := make([]byte, padLen)
		rand.Read(pad)
		swapEvery2(pad, pc)
		out = append(out, pad...)
	}
	out = append(out, pc...)
	_, err := c.Conn.Write(out)
	return err
}

func (c *recConn) firstPad(n int) int {
	if c.sent || n == 0 {
		return 0
	}
	return c.pad0
}

func (c *recConn) Write(b []byte) (int, error) {
	c.wmu.Lock()
	defer c.wmu.Unlock()
	if c.waead == nil {
		if err := c.initWriter(); err != nil {
			return 0, err
		}
	}
	done := 0
	for done < len(b) {
		lim := c.nextLimit()
		if lim <= 0 || lim > maxChunk {
			lim = maxChunk
		}
		end := done + lim
		if end > len(b) {
			end = len(b)
		}
		if err := c.writeRecord(b[done:end], c.firstPad(end-done)); err != nil {
			return done, err
		}
		done = end
	}
	return done, nil
}

// writePacket sends one datagram as exactly one record.
func (c *recConn) writePacket(b []byte) error {
	if len(b) == 0 || len(b) > maxChunk {
		return errBadFrame
	}
	c.wmu.Lock()
	defer c.wmu.Unlock()
	if c.waead == nil {
		if err := c.initWriter(); err != nil {
			return err
		}
	}
	return c.writeRecord(b, c.firstPad(len(b)))
}
