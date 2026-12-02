package snell

import (
	"net"

	mh "github.com/metacubex/mihomo/transport/snell"
)

// mihomoStream runs the Snell v4/v5 record layer of the mihomo core (the reference client that
// is known to work against the official snell-server), embedded in-process as a library.
//
// ServerStreamConn is used on purpose: it returns the record layer WITHOUT mihomo's own
// reply handling, so the request/reply bytes stay under the control of client.go (which also
// reports the server's error messages). mihomo maps "version 5" to the v4 record layer.
//
// This file links GPL-3.0 code (github.com/metacubex/mihomo), which is why CK Client is
// distributed under the GPL-3.0 (see ../LICENSE).
type mihomoStream struct {
	net.Conn // *mh.Snell
	buf      []byte
}

func newMihomoStream(raw net.Conn, psk []byte) *mihomoStream {
	return &mihomoStream{Conn: mh.ServerStreamConn(raw, psk, mh.Version4)}
}

// readPacket returns one record = one UDP datagram.
func (m *mihomoStream) readPacket() ([]byte, error) {
	if m.buf == nil {
		m.buf = make([]byte, 65535)
	}
	n, err := m.Conn.Read(m.buf)
	if err != nil {
		return nil, err
	}
	return append([]byte(nil), m.buf[:n]...), nil
}

func (m *mihomoStream) writePacket(p []byte) error {
	_, err := m.Conn.(*mh.Snell).WritePacketFrame(p)
	return err
}
