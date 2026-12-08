package fakecore

import (
	"bufio"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// Proxy is a loopback proxy for tests that records the target of every CONNECT. It refuses each
// one unless it tunnels to a test server, so a test never reaches a real service through it.
type Proxy struct {
	// URL is the value a test gives a channel in sdk.ProxyEnv.
	URL *url.URL
	// Targets gets the host:port of each CONNECT, in order.
	Targets chan string
	// tunnel, when set, is dialled in place of each target.
	tunnel string
	wg     sync.WaitGroup
}

// StartProxy starts a Proxy that stops when the test ends. With a tunnel address it connects every
// CONNECT to that address, a test server, whatever the target; without one it refuses them all.
func StartProxy(t testing.TB, tunnel string) *Proxy {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := &Proxy{URL: &url.URL{Scheme: "http", Host: l.Addr().String()}, Targets: make(chan string, 64), tunnel: tunnel}
	var mu sync.Mutex
	var conns []net.Conn
	closed := false
	p.wg.Add(1)
	go func() {
		defer p.wg.Done()
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			mu.Lock()
			if closed {
				mu.Unlock()
				c.Close()
				return
			}
			conns = append(conns, c)
			p.wg.Add(1)
			mu.Unlock()
			go func() { defer p.wg.Done(); p.serve(c) }()
		}
	}()
	// Closing the clients' connections ends their tunnels too.
	t.Cleanup(func() {
		l.Close()
		mu.Lock()
		closed = true
		for _, c := range conns {
			c.Close()
		}
		mu.Unlock()
		p.wg.Wait()
	})
	return p
}

func (p *Proxy) serve(c net.Conn) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(15 * time.Second))
	r := bufio.NewReader(c)
	req, err := http.ReadRequest(r)
	if err != nil {
		return
	}
	if req.Method != http.MethodConnect {
		c.Write([]byte("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n"))
		return
	}
	select {
	case p.Targets <- req.Host:
	default:
	}
	if p.tunnel == "" {
		c.Write([]byte("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n"))
		return
	}
	upstream, err := net.DialTimeout("tcp", p.tunnel, 5*time.Second)
	if err != nil {
		c.Write([]byte("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n"))
		return
	}
	defer upstream.Close()
	c.SetDeadline(time.Time{})
	if _, err := c.Write([]byte("HTTP/1.1 200 Connection Established\r\n\r\n")); err != nil {
		return
	}
	sent := make(chan struct{})
	go func() {
		defer close(sent)
		r.WriteTo(upstream)
		upstream.Close()
	}()
	io.Copy(c, upstream)
	c.Close()
	<-sent
}

// Next returns the next CONNECT target, failing the test when none comes within ten seconds.
func (p *Proxy) Next(t testing.TB) string {
	t.Helper()
	select {
	case target := <-p.Targets:
		return target
	case <-time.After(10 * time.Second):
		t.Fatal("no CONNECT reached the proxy")
		return ""
	}
}

// Dials records the connections a guard refused.
type Dials struct {
	mu      sync.Mutex
	refused []string
}

// Refused returns the addresses a guarded dial refused, in order.
func (d *Dials) Refused() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	return slices.Clone(d.refused)
}

// Dial connects to an allowed address and refuses, and records, any other.
func (d *Dials) Dial(allowed ...string) func(context.Context, string, string) (net.Conn, error) {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		if slices.Contains(allowed, address) {
			return (&net.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, network, address)
		}
		d.mu.Lock()
		d.refused = append(d.refused, address)
		d.mu.Unlock()
		return nil, errors.New("fakecore: a test may not dial " + address)
	}
}

// GuardDial makes http.DefaultTransport, and every transport cloned from it during the test,
// connect only to allowed addresses, so a channel that skips its proxy reaches no real service.
// Tests that call it must not run in parallel.
func GuardDial(t testing.TB, allowed ...string) *Dials {
	t.Helper()
	d := &Dials{}
	saved := http.DefaultTransport
	guarded := saved.(*http.Transport).Clone()
	guarded.DialContext = d.Dial(allowed...)
	guarded.DialTLSContext = nil
	http.DefaultTransport = guarded
	t.Cleanup(func() { http.DefaultTransport = saved })
	return d
}

// Sentinel is a loopback listener that a test expects nothing to reach, such as the target of a
// connection that must go through a proxy that refuses it.
type Sentinel struct {
	// Addr is where it listens, as host:port.
	Addr string
	hits atomic.Int32
}

// StartSentinel starts a Sentinel that stops when the test ends.
func StartSentinel(t testing.TB) *Sentinel {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	s := &Sentinel{Addr: l.Addr().String()}
	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			s.hits.Add(1)
			c.Close()
		}
	}()
	t.Cleanup(func() { l.Close(); <-done })
	return s
}

// Touched reports whether anything connected to it.
func (s *Sentinel) Touched() bool { return s.hits.Load() > 0 }
