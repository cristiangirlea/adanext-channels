package sdk

import (
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
)

// ProxyEnv is the variable through which Ada gives a channel the proxy every request must take.
// A channel never reads the usual proxy variables: only Ada decides how it reaches the network.
const ProxyEnv = "ADA_CHANNEL_PROXY"

var errProxy = errors.New(ProxyEnv + " must be http://127.0.0.1:PORT or http://[::1]:PORT")

// Proxy reads the value of ProxyEnv: nil when Ada set none, an error for anything but a loopback
// http:// address with a port. A channel stops on that error, since going direct would get
// around the limit Ada asked for.
func Proxy(value string) (*url.URL, error) {
	if value == "" {
		return nil, nil
	}
	u, err := url.Parse(value)
	if err != nil || u.Scheme != "http" || u.Opaque != "" || u.User != nil || (u.Path != "" && u.Path != "/") ||
		u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
		return nil, errProxy
	}
	host, port, err := net.SplitHostPort(u.Host)
	if err != nil {
		return nil, errProxy
	}
	addr, err := netip.ParseAddr(host)
	if n, perr := strconv.ParseUint(port, 10, 16); err != nil || addr.Zone() != "" || addr.Is4In6() || !addr.IsLoopback() || perr != nil || n == 0 {
		return nil, errProxy
	}
	return &url.URL{Scheme: "http", Host: u.Host}, nil
}

// Transport returns an HTTP transport that sends every request through proxy, or straight out
// when proxy is nil.
func Transport(proxy *url.URL) *http.Transport {
	t := http.DefaultTransport.(*http.Transport).Clone()
	t.Proxy = nil
	if proxy != nil {
		t.Proxy = http.ProxyURL(proxy)
	}
	return t
}
