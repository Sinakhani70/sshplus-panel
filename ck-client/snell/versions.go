package snell

import (
	"crypto/aes"
	"crypto/cipher"
	"errors"
	"io"
	"net"

	"github.com/xjasonlyu/tun2socks/v2/transport/shadowsocks/shadowaead"
	"golang.org/x/crypto/argon2"
	"golang.org/x/crypto/chacha20poly1305"
)

// stream is what the client needs from a Snell record layer; it hides the
// differences between the protocol generations:
//
//	v1      ChaCha20-Poly1305 chunks (shadowsocks-style AEAD stream), no UDP
//	v2      AES-128-GCM chunks, "connect v2" command, no UDP
//	v3      AES-128-GCM chunks, UDP over TCP
//	v4, v5  the padded record layer of record.go (v5 servers accept v4 clients)
//
// Every generation derives its key with Argon2id from the PSK and a per-direction salt.
type stream interface {
	net.Conn
	readPacket() ([]byte, error) // one record / chunk = one UDP datagram
	writePacket([]byte) error
}

// Version limits of this client.
const (
	MinVersion = 1
	MaxVersion = 5
)

func normVersion(v int) int {
	if v < MinVersion || v > MaxVersion {
		return 5 // unset: the panel's default
	}
	return v
}

// newStream is the client side. For v4/v5 it runs mihomo's reference record layer (see mihomo.go);
// newServerStream (used by the in-process test server) keeps our own implementation, so the
// client and server tests exercise two independent implementations against each other.
func newStream(raw net.Conn, psk []byte, version int) stream {
	if normVersion(version) >= 4 {
		return newMihomoStream(raw, psk)
	}
	return newServerStream(raw, psk, version)
}

func newServerStream(raw net.Conn, psk []byte, version int) stream {
	switch normVersion(version) {
	case 1:
		return &aeadStream{Conn: shadowaead.NewConn(raw, snellCipher{psk: psk, keySize: 32, mk: chacha20poly1305.New})}
	case 2, 3:
		return &aeadStream{Conn: shadowaead.NewConn(raw, snellCipher{psk: psk, keySize: 16, mk: aesGCM})}
	}
	return newRecConn(raw, psk)
}

func aesGCM(key []byte) (cipher.AEAD, error) {
	b, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(b)
}

// snellCipher plugs Snell's key derivation into the AEAD-stream implementation.
type snellCipher struct {
	psk     []byte
	keySize int
	mk      func(key []byte) (cipher.AEAD, error)
}

func (c snellCipher) KeySize() int  { return c.keySize }
func (c snellCipher) SaltSize() int { return 16 }
func (c snellCipher) key(salt []byte) []byte {
	return argon2.IDKey(c.psk, salt, 3, 8, 1, 32)[:c.keySize]
}
func (c snellCipher) Encrypter(salt []byte) (cipher.AEAD, error) { return c.mk(c.key(salt)) }
func (c snellCipher) Decrypter(salt []byte) (cipher.AEAD, error) { return c.mk(c.key(salt)) }

// aeadStream is the v1-v3 record layer.
type aeadStream struct{ *shadowaead.Conn }

func (a *aeadStream) Read(b []byte) (int, error) {
	n, err := a.Conn.Read(b)
	if errors.Is(err, shadowaead.ErrZeroChunk) {
		return n, io.EOF // the peer's "end of stream" chunk
	}
	return n, err
}

func (a *aeadStream) readPacket() ([]byte, error) {
	buf := make([]byte, maxChunk+64) // large enough that one Read returns exactly one chunk
	n, err := a.Read(buf)
	if err != nil {
		return nil, err
	}
	return buf[:n], nil
}

func (a *aeadStream) writePacket(b []byte) error {
	if len(b) == 0 || len(b) > maxChunk {
		return errBadFrame
	}
	_, err := a.Conn.Write(b) // <= 0x3FFF bytes: one chunk
	return err
}
