package main

import (
	"io"
	"net"
	"net/netip"
	"sync"
	"time"
)

func parseAddrPort(s string) (netip.AddrPort, error) { return netip.ParseAddrPort(s) }

// pipe copies in both directions until either side finishes.
func pipe(a, b net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	cp := func(dst, src net.Conn) {
		defer wg.Done()
		io.Copy(dst, src)
		if cw, ok := dst.(interface{ CloseWrite() error }); ok {
			cw.CloseWrite()
		} else {
			dst.SetReadDeadline(time.Now().Add(5 * time.Second))
		}
	}
	go cp(a, b)
	go cp(b, a)
	wg.Wait()
	a.Close()
	b.Close()
}

// LogBuf keeps the most recent log lines for the UI.
type LogBuf struct {
	mu    sync.Mutex
	lines []string
	seq   int // lines ever added; the UI compares it, because len() stops changing once the buffer is full
}

func (l *LogBuf) Add(s string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.seq++
	l.lines = append(l.lines, time.Now().Format("15:04:05 ")+s)
	if len(l.lines) > 300 {
		l.lines = l.lines[len(l.lines)-300:]
	}
}

// Seq counts every line ever added.
func (l *LogBuf) Seq() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.seq
}

func (l *LogBuf) Snapshot() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return append([]string(nil), l.lines...)
}

// resolveIP returns an IP literal for host (IPv4 preferred), or "" if it cannot be resolved.
func resolveIP(host string) string {
	if ip := net.ParseIP(host); ip != nil {
		return host
	}
	ips, err := net.LookupIP(host)
	if err != nil {
		return ""
	}
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			return v4.String()
		}
	}
	if len(ips) > 0 {
		return ips[0].String()
	}
	return ""
}
