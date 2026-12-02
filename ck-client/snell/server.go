package snell

import (
	"encoding/binary"
	"io"
	"net"
	"strconv"
)

// Serve handles one accepted connection as a minimal Snell (v4 record layer)
// server: TCP connect requests are relayed to the (optionally remapped) target
// and UDP sessions echo every datagram back. It exists for tests and for
// checking a client against this implementation; it is not a production server.
func Serve(raw net.Conn, psk string, remap func(hostport string) string) {
	ServeVersion(raw, psk, 5, remap)
}

// ServeVersion is Serve for a given protocol generation (1-5).
func ServeVersion(raw net.Conn, psk string, version int, remap func(hostport string) string) {
	defer raw.Close()
	rc := newServerStream(raw, []byte(psk), version)
	var hdr [3]byte
	if _, err := io.ReadFull(rc, hdr[:]); err != nil || hdr[0] != protoVersion {
		return
	}
	switch hdr[1] {
	case cmdConnect, cmdConnectV2:
		var l [1]byte
		io.ReadFull(rc, l[:])
		host := make([]byte, l[0])
		io.ReadFull(rc, host)
		var p [2]byte
		io.ReadFull(rc, p[:])
		target := net.JoinHostPort(string(host), strconv.Itoa(int(binary.BigEndian.Uint16(p[:]))))
		if remap != nil {
			target = remap(target)
		}
		up, err := net.Dial("tcp", target)
		if err != nil {
			rc.Write([]byte{replyError, 1, 4, 'f', 'a', 'i', 'l'})
			return
		}
		defer up.Close()
		rc.Write([]byte{replyTunnel})
		go io.Copy(up, rc)
		io.Copy(rc, up)
	case cmdUDP:
		rc.Write([]byte{replyTunnel})
		for {
			pkt, err := rc.readPacket()
			if err != nil {
				return
			}
			// request 1, 0, 4|6, ip, port, data  ->  response 4|6, ip, port, data
			if len(pkt) < 3+4+2 || pkt[0] != cmdUDPForward || pkt[1] != 0 {
				return
			}
			rc.writePacket(append([]byte(nil), pkt[2:]...))
		}
	}
}
