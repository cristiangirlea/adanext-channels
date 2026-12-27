package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/cristiangirlea/adanext-channels/sdk"
	p "github.com/cristiangirlea/harness/contracts/pluginproto"
)

func TestMultipartConflictDoesNotPoisonSDK(t *testing.T) {
	for _, changed := range []struct{ name, text string }{{"single", "changed"}, {"multipart", strings.Repeat("b", 3000) + "changed"}} {
		t.Run(changed.name, func(t *testing.T) {
			prefix := strings.Repeat("a", 3000)
			var posts capture
			var calls atomic.Int32
			f := setup(t, func(w http.ResponseWriter, r *http.Request) {
				var msg outgoing
				if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
					t.Error(err)
					w.WriteHeader(400)
					return
				}
				n := calls.Add(1)
				fmt.Fprintln(&posts, msg.Text)
				if n == 2 {
					w.Header().Set("Retry-After", "1")
					w.WriteHeader(429)
					return
				}
				fmt.Fprintf(w, `{"ok":true,"ts":"1700000001.%06d"}`, n)
			})
			core := f.start()
			original := p.Deliver{ID: "retry", ChatID: "D123", Text: prefix + "tail"}
			if sent, failed := core.Deliver(original); sent != nil || failed == nil || failed.Error.Code != p.CodeRateLimited {
				t.Fatal(sent, failed)
			}
			other := original
			other.Text = changed.text
			if sent, failed := core.Deliver(other); sent != nil || failed == nil || failed.Error.Code != p.CodeBadRequest || calls.Load() != 2 {
				t.Fatal(sent, failed, calls.Load())
			}
			if sent, failed := core.Deliver(original); failed != nil || sent == nil || sent.MessageID != "D123:1700000001.000003" {
				t.Fatal(sent, failed)
			}
			if calls.Load() != 3 || posts.String() != prefix+"\ntail\ntail\n" {
				t.Fatal("original confirmed prefix was repeated or tail suppressed")
			}
		})
	}
}

func TestMultipartCancellationReleasesReservationAndKeepsProgress(t *testing.T) {
	prefix := strings.Repeat("x", 3000)
	d := p.Deliver{ID: "cancel-test", ChatID: "D123", Text: prefix + "tail"}
	entered, release := make(chan struct{}), make(chan struct{})
	var once sync.Once
	unblock := func() { once.Do(func() { close(release) }) }
	defer unblock()
	var calls, prefixes, tails atomic.Int32
	f := setup(t, func(w http.ResponseWriter, r *http.Request) {
		var msg outgoing
		if err := json.NewDecoder(r.Body).Decode(&msg); err != nil {
			t.Error(err)
			w.WriteHeader(400)
			return
		}
		n := calls.Add(1)
		if msg.Text == prefix {
			prefixes.Add(1)
		}
		if msg.Text == "tail" && tails.Add(1) == 1 {
			close(entered)
			select {
			case <-r.Context().Done():
				return
			case <-release:
			}
		}
		fmt.Fprintf(w, `{"ok":true,"ts":"1700000001.%06d"}`, n)
	})
	s := f.service()
	defer s.stop()
	whole, finish := context.WithTimeout(t.Context(), 8*time.Second)
	defer finish()
	canceled, cancel := context.WithCancel(whole)
	cancel()
	if _, err := s.Deliver(canceled, d); !errors.Is(err, context.Canceled) || calls.Load() != 0 {
		t.Fatal("canceled delivery posted", err)
	}
	active, stop := context.WithCancel(whole)
	defer stop()
	done := make(chan error, 1)
	go func() { _, err := s.Deliver(active, d); done <- err }()
	select {
	case <-entered:
	case <-whole.Done():
		t.Fatal("delivery did not reach blocked tail")
	}
	if _, err := s.Deliver(whole, d); err == nil {
		t.Fatal("overlapping service invocation admitted")
	}
	changed := d
	changed.Text = "changed single"
	var de *sdk.DeliveryError
	if _, err := s.Deliver(whole, changed); !errors.As(err, &de) || de.Code != p.CodeBadRequest {
		t.Fatal(err)
	}
	if calls.Load() != 2 {
		t.Fatal("overlap or conflict posted")
	}
	if _, err := s.Deliver(whole, p.Deliver{ID: "unrelated", ChatID: "D456", Text: "independent"}); err != nil {
		t.Fatal(err)
	}
	stop()
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Fatal(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("canceled delivery did not complete")
	}
	unblock()
	if _, err := s.Deliver(whole, d); err != nil {
		t.Fatal(err)
	}
	if prefixes.Load() != 1 || tails.Load() != 2 || calls.Load() != 4 {
		t.Fatal("cancellation lost or advanced confirmed progress")
	}
}
