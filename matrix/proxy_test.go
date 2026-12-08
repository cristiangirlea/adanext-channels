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

// serve reads channel.json beside the binary, which a test binary lacks, so these tests start
// the service from the same settings serve reads.
func TestServiceGoesThroughAdaProxy(t *testing.T) {
	proxy := fakecore.StartProxy(t, "")
	// A channel that skipped the proxy would reach no real service, and the test would say so.
	dials := fakecore.GuardDial(t, proxy.URL.Host)
	t.Setenv("ADA_MATRIX_TOKEN", marker)
	t.Setenv("ADA_MATRIX_HOMESERVER", "")
	t.Setenv("ADA_MATRIX_STATE_DIR", t.TempDir())
	t.Setenv(sdk.ProxyEnv, proxy.URL.String())
	cfg, err := readSettings()
	if err != nil {
		t.Fatal(err)
	}
	core := fakecore.Start(t, func(ctx context.Context, in io.Reader, out io.Writer) error {
		s, err := newService(cfg, "", io.Discard)
		if err != nil {
			return err
		}
		return sdk.Run(ctx, info, s, in, out, s.log)
	})
	core.Handshake()
	if target := proxy.Next(t); target != "matrix.org:443" {
		t.Fatalf("first connection to %s, want matrix.org:443 through the proxy", target)
	}
	if refused := dials.Refused(); len(refused) != 0 {
		t.Fatalf("dialled around the proxy: %v", refused)
	}
}

func TestServeRefusesAProxyOffLoopback(t *testing.T) {
	t.Setenv("ADA_MATRIX_TOKEN", marker)
	t.Setenv(sdk.ProxyEnv, "http://192.0.2.1:3128")
	var logs bytes.Buffer
	if code := serve(t.Context(), strings.NewReader(""), io.Discard, &logs); code != p.ExitFailed || !strings.Contains(logs.String(), sdk.ProxyEnv) {
		t.Fatalf("exit %d, log %q: a proxy off loopback must stop the channel", code, logs.String())
	}
}
