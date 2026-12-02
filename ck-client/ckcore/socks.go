package ckcore

import (
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"time"
)

// SocksProxy is a local SOCKS5 server (CONNECT + UDP ASSOCIATE, no auth, loopback only) whose
// connections leave through one profile: an SSH tunnel (TCP via direct-tcpip, UDP via UDPGW)
// or a Snell server. It lets a Clash/mihomo based client use an SSH account as an ordinary
// `type: socks5` node.
//
// The tunnel is opened on the first request and re-opened (with a pause between attempts)
// whenever it has died, so the proxy outlives server restarts and network changes.
type SocksProxy struct {
	p    *profile
	logf func(string, ...any)
	ln   net.Listener

	mu       sync.Mutex
	out      outbound
	lastTry  time.Time
	closed   bool
	onPin    func(string)
	profJSON string
}

// StartSocks serves the profile (JSON as in NewEngine) on listen, e.g. "127.0.0.1:0".
func StartSocks(profileJSON, listen string, logf func(string, ...any)) (*SocksProxy, error) {
	p, err := parseProfileJSON(profileJSON)
	if err != nil {
		return nil, err
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	ln, err := net.Listen("tcp", listen)
	if err != nil {
		return nil, err
	}
	s := &SocksProxy{p: p, logf: logf, ln: ln, profJSON: profileJSON}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go s.handle(c)
		}
	}()
	return s, nil
}

// OnHostKey sets the callback that receives the fingerprint pinned on the first connection
// (trust on first use); store it in the profile to keep the pin across restarts.
func (s *SocksProxy) OnHostKey(f func(string)) {
	s.mu.Lock()
	s.onPin = f
	s.mu.Unlock()
}

// Addr is the address the proxy listens on.
func (s *SocksProxy) Addr() string { return s.ln.Addr().String() }

// Close stops the listener and the tunnel.
func (s *SocksProxy) Close() {
	s.mu.Lock()
	s.closed = true
	out := s.out
	s.out = nil
	s.mu.Unlock()
	s.ln.Close()
	if out != nil {
		out.stop()
	}
}

// Stats returns the traffic counters and the latest ping (-1 when unknown).
func (s *SocksProxy) Stats() (up, down, pingMs int64, link bool) {
	s.mu.Lock()
	out := s.out
	s.mu.Unlock()
	if out == nil {
		return 0, 0, -1, false
	}
	return out.counters()
}

// outbound returns the live tunnel, opening it when needed.
func (s *SocksProxy) outbound() (outbound, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return nil, errors.New("closed")
	}
	if s.out != nil {
		if _, _, _, link := s.out.counters(); link {
			return s.out, nil
		}
		s.out.stop()
		s.out = nil
	}
	if d := time.Since(s.lastTry); d < 2*time.Second {
		time.Sleep(2*time.Second - d) // do not hammer a server that is down
	}
	s.lastTry = time.Now()
	var out outbound
	if s.p.isSnell() {
		so := newSnellOut(s.p, s.logf)
		if err := so.start(); err != nil {
			return nil, err
		}
		out = so
	} else {
		t := newTunnel(s.p, s.logf, s.onPin, nil)
		if err := t.start(); err != nil {
			return nil, err
		}
		out = t
	}
	s.logf("%s: tunnel up", s.p.Name)
	s.out = out
	return out, nil
}

func (s *SocksProxy) handle(c net.Conn) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(20 * time.Second))
	var h [2]byte
	if _, err := io.ReadFull(c, h[:]); err != nil || h[0] != 5 {
		return
	}
	if _, err := io.ReadFull(c, make([]byte, h[1])); err != nil {
		return
	}
	c.Write([]byte{5, 0})
	var r [4]byte
	if _, err := io.ReadFull(c, r[:]); err != nil || r[0] != 5 {
		return
	}
	host, err := socksAddr(c, r[3])
	if err != nil {
		socksReply(c, 8, nil)
		return
	}
	var pb [2]byte
	if _, err := io.ReadFull(c, pb[:]); err != nil {
		return
	}
	port := binary.BigEndian.Uint16(pb[:])
	switch r[1] {
	case 1: // CONNECT
		out, err := s.outbound()
		if err != nil {
			s.logf("%s: %v", s.p.Name, err)
			socksReply(c, 1, nil)
			return
		}
		up, err := out.dialTCP(net.JoinHostPort(host, strconv.Itoa(int(port))))
		if err != nil {
			socksReply(c, 5, nil)
			return
		}
		socksReply(c, 0, &net.UDPAddr{IP: net.IPv4zero})
		c.SetDeadline(time.Time{})
		pipe(c, up)
	case 3: // UDP ASSOCIATE
		s.udpAssociate(c)
	default:
		socksReply(c, 7, nil)
	}
}

func socksAddr(c net.Conn, atyp byte) (string, error) {
	switch atyp {
	case 1:
		var b [4]byte
		_, err := io.ReadFull(c, b[:])
		return net.IP(b[:]).String(), err
	case 4:
		var b [16]byte
		_, err := io.ReadFull(c, b[:])
		return net.IP(b[:]).String(), err
	case 3:
		var l [1]byte
		if _, err := io.ReadFull(c, l[:]); err != nil {
			return "", err
		}
		b := make([]byte, l[0])
		_, err := io.ReadFull(c, b)
		return string(b), err
	}
	return "", errors.New("bad address type")
}

func socksReply(c net.Conn, code byte, a *net.UDPAddr) {
	ip, port := net.IPv4zero.To4(), 0
	if a != nil {
		if v4 := a.IP.To4(); v4 != nil {
			ip = v4
		}
		port = a.Port
	}
	b := []byte{5, code, 0, 1}
	b = append(b, ip...)
	b = binary.BigEndian.AppendUint16(b, uint16(port))
	c.Write(b)
}

func (s *SocksProxy) udpAssociate(ctl net.Conn) {
	out, err := s.outbound()
	if err != nil || !out.udpEnabled() {
		socksReply(ctl, 7, nil)
		return
	}
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		socksReply(ctl, 1, nil)
		return
	}
	defer pc.Close()
	socksReply(ctl, 0, pc.LocalAddr().(*net.UDPAddr))
	ctl.SetDeadline(time.Time{})
	go func() { io.Copy(io.Discard, ctl); pc.Close() }() // the association ends with the control connection

	type uflow struct {
		sess flow
		src  net.Addr
		hdr  []byte
	}
	flows := map[netip.AddrPort]*uflow{}
	buf := make([]byte, 65535)
	for {
		n, src, err := pc.ReadFrom(buf)
		if err != nil {
			for _, f := range flows {
				f.sess.Close()
			}
			return
		}
		if n < 10 || buf[2] != 0 { // RSV(2) FRAG(1) ATYP ADDR PORT DATA
			continue
		}
		var dst netip.AddrPort
		var off int
		switch buf[3] {
		case 1:
			a, _ := netip.AddrFromSlice(buf[4:8])
			dst, off = netip.AddrPortFrom(a, binary.BigEndian.Uint16(buf[8:10])), 10
		case 4:
			if n < 22 {
				continue
			}
			a, _ := netip.AddrFromSlice(buf[4:20])
			dst, off = netip.AddrPortFrom(a, binary.BigEndian.Uint16(buf[20:22])), 22
		default:
			continue // domain names are not supported over UDP relays
		}
		f := flows[dst]
		if f == nil {
			sess, err := out.openUDP(dst)
			if err != nil {
				continue
			}
			f = &uflow{sess: sess, src: src, hdr: append([]byte(nil), buf[:off]...)}
			flows[dst] = f
			go func(f *uflow) {
				for {
					d, err := f.sess.Recv(2 * time.Minute)
					if err != nil {
						return
					}
					pc.WriteTo(append(append([]byte(nil), f.hdr...), d...), f.src)
				}
			}(f)
		}
		f.sess.Send(buf[off:n])
	}
}
