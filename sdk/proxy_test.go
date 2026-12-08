package sdk_test

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/cristiangirlea/adanext-channels/sdk"
	"github.com/cristiangirlea/adanext-channels/sdk/fakecore"
)

func TestProxyValue(t *testing.T) {
	for value, want := range map[string]string{
		"":                       "",
		"http://127.0.0.1:3128":  "http://127.0.0.1:3128",
		"http://127.0.0.1:3128/": "http://127.0.0.1:3128",
		"http://127.9.0.1:80":    "http://127.9.0.1:80",
		"http://[::1]:65535":     "http://[::1]:65535",
	} {
		got, err := sdk.Proxy(value)
		if err != nil || (got == nil) != (want == "") || got != nil && got.String() != want {
			t.Errorf("Proxy(%q) = %v, %v; want %q", value, got, err, want)
		}
	}
	for _, value := range []string{
		"127.0.0.1:3128",
		"https://127.0.0.1:3128",
		"socks5://127.0.0.1:1080",
		"http://localhost:3128",
		"http://10.0.0.1:3128",
		"http://192.0.2.1:3128",
		"http://[::ffff:127.0.0.1]:3128",
		"http://[fe80::1%25eth0]:3128",
		"http://127.0.0.1",
		"http://127.0.0.1:",
		"http://127.0.0.1:0",
		"http://127.0.0.1:65536",
		"http://127.0.0.1:+80",
		"http://user:pass@127.0.0.1:3128",
		"http://127.0.0.1:3128/path",
		"http://127.0.0.1:3128?x=1",
		"http://127.0.0.1:3128?",
		"http://127.0.0.1:3128#x",
		"http:127.0.0.1:3128",
		" http://127.0.0.1:3128",
	} {
		if got, err := sdk.Proxy(value); err == nil {
			t.Errorf("Proxy(%q) = %v, want an error", value, got)
		}
	}
}

func TestTransportGoesThroughTheProxy(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("ok"))
	}))
	defer srv.Close()
	proxy := fakecore.StartProxy(t, srv.Listener.Addr().String())
	// The test certificate names example.com, which nothing dials: the proxy tunnels to srv.
	dials := fakecore.GuardDial(t, proxy.URL.Host)
	transport := sdk.Transport(proxy.URL)
	transport.TLSClientConfig = srv.Client().Transport.(*http.Transport).TLSClientConfig
	resp, err := (&http.Client{Transport: transport}).Get("https://example.com/api")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	transport.CloseIdleConnections()
	if target := proxy.Next(t); target != "example.com:443" {
		t.Fatalf("CONNECT %s, want example.com:443", target)
	}
	if refused := dials.Refused(); len(refused) != 0 {
		t.Fatalf("dialled around the proxy: %v", refused)
	}
}

func TestTransportNeverGoesAroundARefusingProxy(t *testing.T) {
	proxy := fakecore.StartProxy(t, "")
	dials := fakecore.GuardDial(t, proxy.URL.Host)
	transport := sdk.Transport(proxy.URL)
	defer transport.CloseIdleConnections()
	if resp, err := (&http.Client{Transport: transport}).Get("https://api.invalid/x"); err == nil {
		resp.Body.Close()
		t.Fatal("request succeeded past a refusing proxy")
	}
	if target := proxy.Next(t); target != "api.invalid:443" {
		t.Fatalf("CONNECT %s, want api.invalid:443", target)
	}
	if refused := dials.Refused(); len(refused) != 0 {
		t.Fatalf("dialled around the refusing proxy: %v", refused)
	}
}

func TestTransportIgnoresTheProxyVariables(t *testing.T) {
	t.Setenv("HTTPS_PROXY", "http://127.0.0.1:9")
	t.Setenv("HTTP_PROXY", "http://127.0.0.1:9")
	if sdk.Transport(nil).Proxy != nil {
		t.Fatal("a channel without Ada's proxy would use the proxy variables")
	}
}
