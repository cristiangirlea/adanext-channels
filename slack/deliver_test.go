package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/cristiangirlea/adanext-channels/sdk"
	p "github.com/cristiangirlea/harness/contracts/pluginproto"
)

func TestDelivery(t *testing.T) {
	type element struct {
		Type, Style, Value string
		ActionID           string `json:"action_id"`
		Text               struct{ Type, Text string }
	}
	type block struct {
		Type     string
		Text     struct{ Type, Text string }
		Elements []element
	}
	var calls atomic.Int32
	var joined capture
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/chat.postMessage" || r.Method != "POST" {
			t.Error("wrong delivery endpoint")
		}
		var msg struct {
			Channel, Text string
			Thread        string `json:"thread_ts"`
			UnfurlLinks   *bool  `json:"unfurl_links"`
			UnfurlMedia   *bool  `json:"unfurl_media"`
			Blocks        []block
		}
		if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
			t.Error(err)
		}
		if msg.Channel != "D123" || msg.Thread != "1700000000.000002" || msg.UnfurlMedia == nil || *msg.UnfurlMedia || msg.UnfurlLinks == nil || *msg.UnfurlLinks || len(msg.Text) > 3000 || strings.TrimSpace(msg.Text) == "" {
			t.Error("invalid post")
		}
		fmt.Fprint(&joined, msg.Text)
		n := calls.Add(1)
		if n == 1 && len(msg.Blocks) > 0 {
			t.Error("buttons on first part")
		}
		if n == 2 {
			if len(msg.Blocks) != 6 || msg.Blocks[0].Type != "section" || msg.Blocks[0].Text.Type != "plain_text" ||
				msg.Blocks[0].Text.Text != "&<!channel><@U123>&lt;" || msg.Text != "&amp;&lt;!channel&gt;&lt;@U123&gt;&amp;lt;" {
				t.Error("incorrect blocks")
			} else {
				for i, row := range msg.Blocks[1:] {
					if row.Type != "actions" || len(row.Elements) != 5 {
						t.Error("incorrect row")
					}
					for j, b := range row.Elements {
						idx := i*5 + j
						style := ""
						if idx == 0 {
							style = "primary"
						}
						if b.Type != "button" || b.Text.Type != "plain_text" || b.Text.Text != "choose" || b.ActionID != "ada_"+strconv.Itoa(idx) || b.Value != "delivery\x1f"+strconv.Itoa(idx) || b.Style != style {
							t.Error("incorrect button")
						}
					}
				}
			}
		}
		fmt.Fprintf(w, `{"ok":true,"ts":"1700000001.%06d"}`, n)
	})
	s := f.service()
	defer s.stop()
	reply := "D123:1700000000.000002"
	d := p.Deliver{ID: "delivery", ChatID: "D123", ReplyTo: &reply, Text: strings.Repeat(" ", 3000) + strings.Repeat("x", 2999) + "&<!channel><@U123>&lt;"}
	for i := range 25 {
		d.Buttons = append(d.Buttons, p.Button{Label: "choose", ID: strconv.Itoa(i)})
	}
	id, err := s.Deliver(t.Context(), d)
	if err != nil || id != "D123:1700000001.000002" || joined.String() != strings.Repeat("x", 2999)+"&amp;&lt;!channel&gt;&lt;@U123&gt;&amp;lt;" {
		t.Fatal("wrong delivery result", id, err)
	}
	for _, change := range []func(*p.Deliver){
		func(d *p.Deliver) { d.Buttons = append(d.Buttons, p.Button{}) },
		func(d *p.Deliver) { d.Text = " \n " },
		func(d *p.Deliver) { d.ID = strings.Repeat("é", 1000) },
		func(d *p.Deliver) { d.ID = "a\x1fb" },
		func(d *p.Deliver) { d.ChatID = "C321" },
	} {
		invalid := d
		change(&invalid)
		_, err := s.Deliver(t.Context(), invalid)
		var de *sdk.DeliveryError
		if !errors.As(err, &de) || de.Code != p.CodeBadRequest {
			t.Fatal("invalid delivery accepted", err)
		}
	}
	if calls.Load() != 2 {
		t.Fatal("partial invalid delivery")
	}
}

func TestMultipartRetry(t *testing.T) {
	reply := "D123:1700000000.000002"
	d := p.Deliver{ID: "retry", ChatID: "D123", ReplyTo: &reply,
		Text:    strings.Repeat("x", 3000) + strings.Repeat("y", 2999) + "&end",
		Buttons: []p.Button{{ID: "go", Label: "Go"}}}
	parts := messageParts(d.Text)
	want := []int{0, 0, 1, 1, 1, 2, 2}
	var calls atomic.Int32
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		var msg outgoing
		if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
			t.Error(err)
		}
		n := int(calls.Add(1))
		if n > len(want) || msg.Text != parts[want[n-1]] || msg.Thread != "1700000000.000002" ||
			msg.Channel != d.ChatID || (len(msg.Blocks) > 0) != (want[n-1] == 2) {
			t.Errorf("unexpected part or routing at post %d", n)
		}
		switch n {
		case 1, 3:
			w.Header().Set("Retry-After", "9")
			w.WriteHeader(429)
		case 4:
			fmt.Fprint(w, `{"ok":true,"ts":"invalid"}`)
		case 6:
			w.WriteHeader(503)
		default:
			fmt.Fprintf(w, `{"ok":true,"ts":"1700000001.%06d"}`, n)
		}
	})
	s := f.service()
	defer s.stop()
	for _, code := range []string{p.CodeRateLimited, p.CodeRateLimited, p.CodeInternal, p.CodeInternal} {
		id, err := s.Deliver(t.Context(), d)
		var de *sdk.DeliveryError
		if id != "" || !errors.As(err, &de) || de.Code != code || code == p.CodeRateLimited && de.RetryAfter != 9*time.Second {
			t.Fatalf("want %s, got %q, %v", code, id, err)
		}
	}
	if id, err := s.Deliver(t.Context(), d); err != nil || id != "D123:1700000001.000007" {
		t.Fatal(id, err)
	}
}

func TestMultipartIsolation(t *testing.T) {
	d := p.Deliver{ID: "original", ChatID: "D123", Text: strings.Repeat("a", 3000) + "tail",
		Buttons: []p.Button{{ID: "go", Label: "Go"}}}
	started, release := make(chan struct{}), make(chan struct{})
	var calls atomic.Int32
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		var msg outgoing
		if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
			t.Error(err)
		}
		n := calls.Add(1)
		if (msg.Text == "tail") != (n == 2 || n == 4 || n == 5 || n == 7) {
			t.Errorf("wrong part at post %d", n)
		}
		if n == 2 {
			close(started)
			<-release
			w.WriteHeader(503)
			return
		}
		fmt.Fprintf(w, `{"ok":true,"ts":"1700000001.%06d"}`, n)
	})
	s := f.service()
	defer s.stop()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	done := make(chan error, 1)
	go func() {
		_, err := s.Deliver(ctx, d)
		done <- err
	}()
	select {
	case <-started:
	case <-ctx.Done():
		close(release)
		t.Fatal(ctx.Err())
	}
	_, duplicate := s.Deliver(ctx, d)
	other := d
	other.ID = "independent"
	id, err := s.Deliver(ctx, other)
	close(release)
	if first := <-done; first == nil || duplicate == nil || err != nil || id != "D123:1700000001.000004" {
		t.Fatalf("concurrent delivery results: %v, %v, %q, %v", first, duplicate, id, err)
	}

	reply := "D123:1700000000.000002"
	for _, change := range []func(*p.Deliver){
		func(d *p.Deliver) { d.Text += "!" },
		func(d *p.Deliver) { d.ChatID = "D456" },
		func(d *p.Deliver) { d.ReplyTo = &reply },
		func(d *p.Deliver) { d.Buttons[0].Label = "Stop" },
		func(d *p.Deliver) { d.Buttons[0].ID = "stop" },
	} {
		changed := d
		changed.Buttons = append([]p.Button(nil), d.Buttons...)
		change(&changed)
		_, err := s.Deliver(ctx, changed)
		var de *sdk.DeliveryError
		if !errors.As(err, &de) || de.Code != p.CodeBadRequest || calls.Load() != 4 {
			t.Fatal("changed delivery was not rejected before posting", err)
		}
	}
	// Resume the original, then check that completion releases its ID.
	for _, want := range []string{"D123:1700000001.000005", "D123:1700000001.000007"} {
		if id, err := s.Deliver(ctx, d); err != nil || id != want {
			t.Fatal(id, err)
		}
	}
}

func TestMultipartCapacity(t *testing.T) {
	s := &service{multipart: make(map[[32]byte]partProgress)}
	key := func(i int) [32]byte { return sha256.Sum256([]byte(strconv.Itoa(i))) }
	for i := range maxMultipart {
		s.multipart[key(i)] = partProgress{active: true}
	}
	d := p.Deliver{ID: strconv.Itoa(maxMultipart), ChatID: "D123", Text: strings.Repeat("a", 3001)}
	if _, err := s.beginDelivery(key(maxMultipart), d); err == nil {
		t.Fatal("evicted an active delivery")
	}
	s.multipart[key(1)] = partProgress{next: 1}
	s.multipart[key(2)] = partProgress{next: 1}
	if _, err := s.beginDelivery(key(maxMultipart), d); err == nil {
		t.Fatal("evicted an incomplete delivery")
	}
	if len(s.multipart) != maxMultipart || s.multipart[key(1)].next != 1 || s.multipart[key(2)].next != 1 {
		t.Fatal("capacity admission discarded confirmed progress")
	}
	// A completed entry frees its slot; an unacknowledged failure does too.
	s.finishDelivery(key(0), partProgress{next: 1}, true)
	progress, err := s.beginDelivery(key(maxMultipart), d)
	if err != nil || len(s.multipart) != maxMultipart {
		t.Fatal("available slot was not admitted", err)
	}
	s.finishDelivery(key(maxMultipart), progress, false)
	if len(s.multipart) != maxMultipart-1 {
		t.Fatal("no-progress failure retained a slot")
	}
}

func TestReplyToThreadAfterEviction(t *testing.T) {
	posts := make(chan string, 3)
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		var msg outgoing
		if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
			t.Error(err)
		}
		posts <- msg.Thread
		fmt.Fprint(w, `{"ok":true,"ts":"1700000001.000001"}`)
	})
	s := f.service()
	defer s.stop()
	m := message{Type: "message", ChannelType: "im", Channel: "D123", User: "U1", Thread: "1700000000.000000"}
	for i := 1; i <= 4097; i++ {
		m.TS = fmt.Sprintf("1700000000.%06d", i)
		s.fromMessage(m)
		s.fromMessage(m) // Slack can replay the same message.
	}
	for _, tc := range []struct{ ts, want string }{
		{"1700000000.000001", "1700000000.000001"},
		{"1700000000.000002", m.Thread},
		{"1700000000.004097", m.Thread},
	} {
		ref := m.Channel + ":" + tc.ts
		if _, err := s.Deliver(t.Context(), p.Deliver{ChatID: m.Channel, ReplyTo: &ref, Text: "reply"}); err != nil {
			t.Fatal(err)
		}
		if got := <-posts; got != tc.want {
			t.Errorf("reply to %s posted in %s, want %s", ref, got, tc.want)
		}
	}
}

func TestRESTFailures(t *testing.T) {
	for _, tc := range []struct {
		err, code string
		http      int
	}{
		{"", p.CodeRateLimited, 429},
		{"ratelimited", p.CodeRateLimited, 200},
		{"rate_limited", p.CodeRateLimited, 200},
		{"invalid_auth", p.CodeUnauthorised, 200},
		{"not_authed", p.CodeUnauthorised, 200},
		{"account_inactive", p.CodeUnauthorised, 200},
		{"token_revoked", p.CodeUnauthorised, 200},
		{"channel_not_found", p.CodeBadRequest, 200},
		{"not_in_channel", p.CodeBadRequest, 200},
		{"is_archived", p.CodeBadRequest, 200},
		{"msg_too_long", p.CodeBadRequest, 200},
		{"no_text", p.CodeBadRequest, 200},
		{appMarker + botMarker, p.CodeInternal, 200},
		{"", p.CodeInternal, 502},
	} {
		t.Run(tc.code+"/"+strconv.Itoa(tc.http), func(t *testing.T) {
			f := setup(t, func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Retry-After", "9")
				w.WriteHeader(tc.http)
				fmt.Fprintf(w, `{"ok":false,"error":%q}`, tc.err)
			})
			s := f.service()
			defer s.stop()
			_, err := s.Deliver(t.Context(), p.Deliver{ID: "test", ChatID: "D1", Text: "hi"})
			var de *sdk.DeliveryError
			if !errors.As(err, &de) || de.Code != tc.code || tc.code == p.CodeRateLimited && de.RetryAfter != 9*time.Second {
				t.Fatal("wrong error mapping")
			}
			checkSecrets(t, err.Error())
		})
	}
}

func TestRedirect(t *testing.T) {
	target := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { t.Error("followed redirect") }))
	defer target.Close()
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
	})
	s := f.service()
	defer s.stop()
	if s.client.Transport.(*http.Transport).Proxy != nil {
		t.Error("proxy enabled")
	}
	if _, err := s.Deliver(t.Context(), p.Deliver{ChatID: "D1", Text: "hi"}); err == nil {
		t.Error("redirect reported success")
	}
}

func TestUnauthorised(t *testing.T) {
	for _, code := range []string{"invalid_auth", "not_authed"} {
		t.Run(code, func(t *testing.T) {
			var opens atomic.Int32
			api := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				opens.Add(1)
				fmt.Fprintf(w, `{"ok":false,"error":%q}`, code)
			}))
			defer api.Close()
			f := setup(t, nil)
			f.cfg.apiBase = api.URL
			s := f.service()
			defer s.stop()
			ctx, cancel := context.WithCancel(t.Context())
			input, host := io.Pipe()
			done := make(chan struct{})
			go func() { defer close(done); sdk.Run(ctx, info, s, input, &f.wire, s.log) }()
			json.NewEncoder(host).Encode(p.Hello{Type: p.TypeHello, Protocols: []string{p.V2}, Host: p.Program{Name: "ada", Version: "1"}})
			select {
			case <-s.done:
			case <-time.After(2 * time.Second):
				t.Error("socket worker did not stop")
			}
			cancel()
			host.Close()
			<-done
			if !strings.Contains(f.wire.String(), p.StateUnauthorised) || f.logs.String() == "" || opens.Load() != 1 {
				t.Fatalf("authentication lifecycle: %d calls, %s", opens.Load(), f.wire.String())
			}
		})
	}
}
