package vless

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/common/structure"
	C "github.com/metacubex/mihomo/constant"
)

// Client dials through one VLESS account.
type Client struct {
	a    outbound.ProxyAdapter
	addr string
}

// New builds the client from a node map; dialAddr (optional) is the server's already resolved IP.
func New(node map[string]any, dialAddr string) (*Client, error) {
	m := withDialAddr(node, dialAddr)
	var opt outbound.VlessOption
	dec := structure.NewDecoder(structure.Option{TagName: "proxy", WeaklyTypedInput: true, KeyReplacer: structure.DefaultKeyReplacer})
	if err := dec.Decode(m, &opt); err != nil {
		return nil, fmt.Errorf("VLESS settings: %w", err)
	}
	a, err := outbound.NewVless(opt)
	if err != nil {
		return nil, fmt.Errorf("VLESS: %w", err)
	}
	return &Client{a: a, addr: net.JoinHostPort(fmt.Sprint(m["server"]), fmt.Sprint(m["port"]))}, nil
}

// Addr is the server address the client connects to.
func (c *Client) Addr() string { return c.addr }

func metaFor(network C.NetWork, hostport string) (*C.Metadata, error) {
	host, ps, err := net.SplitHostPort(hostport)
	if err != nil {
		return nil, err
	}
	port, err := strconv.Atoi(ps)
	if err != nil || port < 1 || port > 65535 {
		return nil, fmt.Errorf("bad port in %q", hostport)
	}
	md := &C.Metadata{NetWork: network, Type: C.INNER, DstPort: uint16(port)}
	if ip, err := netip.ParseAddr(host); err == nil {
		md.DstIP = ip.Unmap()
	} else {
		md.Host = host
	}
	return md, nil
}

// DialTCP opens host:port through the server.
func (c *Client) DialTCP(ctx context.Context, hostport string) (net.Conn, error) {
	md, err := metaFor(C.TCP, hostport)
	if err != nil {
		return nil, err
	}
	return c.a.DialContext(ctx, md)
}

// Flow is one UDP flow to one destination (XUDP).
type Flow struct {
	pc  C.PacketConn
	dst net.Addr
}

// OpenUDP starts a UDP flow to dst.
func (c *Client) OpenUDP(ctx context.Context, dst netip.AddrPort) (*Flow, error) {
	if !c.a.SupportUDP() {
		return nil, errors.New("this VLESS account has no UDP")
	}
	md, err := metaFor(C.UDP, dst.String())
	if err != nil {
		return nil, err
	}
	pc, err := c.a.ListenPacketContext(ctx, md)
	if err != nil {
		return nil, err
	}
	return &Flow{pc: pc, dst: net.UDPAddrFromAddrPort(dst)}, nil
}

func (f *Flow) Send(b []byte) error { _, err := f.pc.WriteTo(b, f.dst); return err }

func (f *Flow) Recv(timeout time.Duration) ([]byte, error) {
	f.pc.SetReadDeadline(time.Now().Add(timeout))
	buf := make([]byte, 65535)
	n, _, err := f.pc.ReadFrom(buf)
	if err != nil {
		return nil, err
	}
	return buf[:n], nil
}

func (f *Flow) Close() { f.pc.Close() }

// UDPSupported reports whether the account can carry UDP.
func (c *Client) UDPSupported() bool { return c.a.SupportUDP() }

// Close releases the connection pool of the transport (gRPC, HTTP/2, XHTTP).
func (c *Client) Close() { c.a.Close() }

// Explain turns the usual failures into advice.
func Explain(err error) string {
	s := err.Error()
	switch {
	case strings.Contains(s, "REALITY authentication failed"):
		return s + " - the server did not accept the REALITY settings: the public key (pbk), the short id (sid) or the SNI differ from the server's, or the server cannot reach its camouflage site. Copy the link again from the panel and check the key pair on the server."
	case strings.Contains(s, "x509") || strings.Contains(s, "certificate"):
		return s + " - the server answered with an ordinary certificate. With REALITY that means the server did not recognise the client: the public key (pbk), short id (sid) or SNI differ from the server's. With plain TLS: wrong SNI, or a self-signed certificate (allowInsecure=1 in the link accepts it)."
	case strings.Contains(s, "connection refused"):
		return s + " - nothing listens on that port: is the VLESS service running and the port open in the firewall?"
	}
	return s
}
