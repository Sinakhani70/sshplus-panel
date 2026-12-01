package snell

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	obfs "github.com/xjasonlyu/tun2socks/v2/transport/simple-obfs"
)

// Config describes one Snell server.
type Config struct {
	Host     string // server name (used for the obfs Host header / SNI default)
	Port     int
	DialAddr string // optional IP to connect to instead of resolving Host
	PSK      string
	Version  int    // 1-5; 5 servers are spoken to with the v4 protocol (0 = 5)
	Obfs     string // "", "off", "http" or "tls"
	ObfsHost string // default "bing.com"
}

const (
	cmdConnect    = 1
	cmdConnectV2  = 5
	cmdUDP        = 6
	cmdUDPForward = 1
	replyTunnel   = 0
	replyError    = 2
	protoVersion  = 1 // first byte of every request
)

func (c *Config) addr() string {
	h := c.Host
	if c.DialAddr != "" {
		h = c.DialAddr
	}
	return net.JoinHostPort(h, strconv.Itoa(c.Port))
}

// ServerError is an error reply of the Snell server: it proves that the PSK was right.
type ServerError struct {
	Code int
	Msg  string
}

func (e *ServerError) Error() string { return fmt.Sprintf("snell server error %d: %s", e.Code, e.Msg) }

// Conn is a proxied TCP stream. The server's reply is consumed on the first Read.
type Conn struct {
	stream
	mu    sync.Mutex
	ready bool
	rerr  error
}

func (c *Conn) waitReady() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ready {
		return c.rerr
	}
	c.ready = true
	var b [1]byte
	if _, err := io.ReadFull(c.stream, b[:]); err != nil {
		c.rerr = err
		return err
	}
	switch b[0] {
	case replyTunnel:
		return nil
	case replyError:
		var h [2]byte // errno, message length
		if _, err := io.ReadFull(c.stream, h[:]); err != nil {
			c.rerr = err
			return err
		}
		msg := make([]byte, h[1])
		io.ReadFull(c.stream, msg)
		c.rerr = &ServerError{Code: int(h[0]), Msg: string(msg)}
	default:
		c.rerr = fmt.Errorf("snell: unexpected reply %d", b[0])
	}
	return c.rerr
}

// WaitReady blocks until the server accepted the request (or refused it).
func (c *Conn) WaitReady() error { return c.waitReady() }

func (c *Conn) Read(b []byte) (int, error) {
	if err := c.waitReady(); err != nil {
		return 0, err
	}
	return c.stream.Read(b)
}

// Counters is shared by all connections of a client to report traffic.
type Counters struct{ Up, Down atomic.Int64 }

type countConn struct {
	net.Conn
	c *Counters
}

func (c *countConn) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	c.c.Down.Add(int64(n))
	return n, err
}
func (c *countConn) Write(b []byte) (int, error) {
	n, err := c.Conn.Write(b)
	c.c.Up.Add(int64(n))
	return n, err
}

func (c *Config) dialRaw(ctx context.Context, ctr *Counters) (net.Conn, error) {
	d := net.Dialer{Timeout: 15 * time.Second, KeepAlive: 30 * time.Second}
	raw, err := d.DialContext(ctx, "tcp", c.addr())
	if err != nil {
		return nil, err
	}
	var conn net.Conn = raw
	if ctr != nil {
		conn = &countConn{Conn: raw, c: ctr}
	}
	host := c.ObfsHost
	if host == "" {
		host = "bing.com"
	}
	switch c.Obfs {
	case "http":
		conn = obfs.NewHTTPObfs(conn, host, strconv.Itoa(c.Port))
	case "tls":
		conn = obfs.NewTLSObfs(conn, host)
	}
	return conn, nil
}

type target struct {
	host string
	port int
}

func parseTarget(hostport string) (target, error) {
	host, ps, err := net.SplitHostPort(hostport)
	if err != nil {
		return target{}, err
	}
	port, err := strconv.Atoi(ps)
	if err != nil || len(host) > 255 || port < 0 || port > 65535 {
		return target{}, errors.New("snell: bad target")
	}
	return target{host, port}, nil
}

// DialTCP opens a stream to target (host:port) through the Snell server.
func (c *Config) DialTCP(ctx context.Context, ctr *Counters, target string) (*Conn, error) {
	if _, err := parseTarget(target); err != nil {
		return nil, err
	}
	raw, err := c.dialRaw(ctx, ctr)
	if err != nil {
		return nil, err
	}
	return c.ConnectOver(raw, target)
}

// ConnectOver sends the connect request for target over an already established
// connection to the server (after the obfs layer, if any). DialTCP uses it;
// tests use it with in-memory pipes.
func (c *Config) ConnectOver(raw net.Conn, target string) (*Conn, error) {
	t, err := parseTarget(target)
	if err != nil {
		raw.Close()
		return nil, err
	}
	host, port := t.host, t.port
	rc := newStream(raw, []byte(c.PSK), c.Version)
	cmd := byte(cmdConnect)
	if normVersion(c.Version) == 2 {
		cmd = cmdConnectV2
	}
	req := make([]byte, 0, 6+len(host))
	req = append(req, protoVersion, cmd, 0, byte(len(host)))
	req = append(req, host...)
	req = binary.BigEndian.AppendUint16(req, uint16(port))
	if _, err := rc.Write(req); err != nil {
		raw.Close()
		return nil, err
	}
	return &Conn{stream: rc}, nil
}

// UDPConn carries datagrams to any destination over one Snell connection.
type UDPConn struct {
	rc stream
}

// UDPSupported reports whether this Snell version can carry UDP (v3 and later).
func (c *Config) UDPSupported() bool { return normVersion(c.Version) >= 3 }

// DialUDP opens a UDP-over-TCP session (Snell v3+/v4/v5 servers).
func (c *Config) DialUDP(ctx context.Context, ctr *Counters) (*UDPConn, error) {
	if !c.UDPSupported() {
		return nil, fmt.Errorf("Snell v%d has no UDP support (v3 and later)", normVersion(c.Version))
	}
	raw, err := c.dialRaw(ctx, ctr)
	if err != nil {
		return nil, err
	}
	return c.UDPOver(raw)
}

// UDPOver starts a UDP-over-TCP session on an established connection to the server.
func (c *Config) UDPOver(raw net.Conn) (*UDPConn, error) {
	if !c.UDPSupported() {
		raw.Close()
		return nil, fmt.Errorf("Snell v%d has no UDP support (v3 and later)", normVersion(c.Version))
	}
	rc := newStream(raw, []byte(c.PSK), c.Version)
	if _, err := rc.Write([]byte{protoVersion, cmdUDP, 0}); err != nil {
		raw.Close()
		return nil, err
	}
	u := &UDPConn{rc: rc}
	// the server acknowledges the UDP session with the same reply byte as a tunnel
	cc := &Conn{stream: rc}
	raw.SetReadDeadline(time.Now().Add(15 * time.Second))
	if err := cc.waitReady(); err != nil {
		raw.Close()
		return nil, err
	}
	raw.SetReadDeadline(time.Time{})
	return u, nil
}

// WriteTo sends one datagram to dst.
func (u *UDPConn) WriteTo(p []byte, dst netip.AddrPort) error {
	a := dst.Addr().Unmap()
	buf := make([]byte, 0, 1+3+16+2+len(p))
	buf = append(buf, cmdUDPForward, 0)
	if a.Is4() {
		buf = append(buf, 4)
	} else {
		buf = append(buf, 6)
	}
	buf = append(buf, a.AsSlice()...)
	buf = binary.BigEndian.AppendUint16(buf, dst.Port())
	buf = append(buf, p...)
	return u.rc.writePacket(buf)
}

// ReadFrom returns the next datagram and its source.
func (u *UDPConn) ReadFrom() ([]byte, netip.AddrPort, error) {
	pkt, err := u.rc.readPacket()
	if err != nil {
		return nil, netip.AddrPort{}, err
	}
	if len(pkt) < 1 {
		return nil, netip.AddrPort{}, errBadFrame
	}
	var n int
	switch pkt[0] {
	case 4:
		n = 4
	case 6:
		n = 16
	default:
		return nil, netip.AddrPort{}, errors.New("snell: unknown UDP address type")
	}
	if len(pkt) < 1+n+2 {
		return nil, netip.AddrPort{}, errBadFrame
	}
	ip, _ := netip.AddrFromSlice(pkt[1 : 1+n])
	port := binary.BigEndian.Uint16(pkt[1+n:])
	return pkt[1+n+2:], netip.AddrPortFrom(ip.Unmap(), port), nil
}

func (u *UDPConn) SetReadDeadline(t time.Time) error { return u.rc.SetReadDeadline(t) }
func (u *UDPConn) Close() error                      { return u.rc.Close() }
