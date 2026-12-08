package main

import (
	"bytes"
	"context"
	"io"
	"strings"
	"testing"

	"github.com/cristiangirlea/adanext-channels/sdk"
	"github.com/cristiangirlea/adanext-channels/sdk/fakecore"
	p "github.com/cristiangirlea/harness/contracts/pluginproto"
)

func TestServeGoesThroughAdaProxy(t *testing.T) {
	proxy := fakecore.StartProxy(t, "")
	// A channel that skipped the proxy would reach no real service, and the test would say so.
	dials := fakecore.GuardDial(t, proxy.URL.Host)
	t.Setenv("ADA_TELEGRAM_TOKEN", marker)
	t.Setenv(sdk.ProxyEnv, proxy.URL.String())
	core := fakecore.Start(t, func(ctx context.Context, in io.Reader, out io.Writer) error {
		serve(ctx, in, out, io.Discard)
		return nil
	})
	core.Handshake()
	if target := proxy.Next(t); target != "api.telegram.org:443" {
		t.Fatalf("first connection to %s, want api.telegram.org:443 through the proxy", target)
	}
	if refused := dials.Refused(); len(refused) != 0 {
		t.Fatalf("dialled around the proxy: %v", refused)
	}
}

func TestServeRefusesAProxyOffLoopback(t *testing.T) {
	t.Setenv("ADA_TELEGRAM_TOKEN", marker)
	t.Setenv(sdk.ProxyEnv, "http://192.0.2.1:3128")
	var logs bytes.Buffer
	if code := serve(t.Context(), strings.NewReader(""), io.Discard, &logs); code != p.ExitFailed || !strings.Contains(logs.String(), sdk.ProxyEnv) {
		t.Fatalf("exit %d, log %q: a proxy off loopback must stop the channel", code, logs.String())
	}
}
