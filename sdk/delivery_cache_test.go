package sdk

import (
	"context"
	"fmt"
	"sync/atomic"
	"testing"

	p "github.com/cristiangirlea/harness/contracts/pluginproto"
)

func TestBadRequestCacheOptOut(t *testing.T) {
	for _, tc := range []struct {
		name     string
		uncached bool
	}{{"ordinary", false}, {"service_opt_out", true}} {
		t.Run(tc.name, func(t *testing.T) {
			var calls atomic.Int32
			h := startHost(t, deliveryService{deliver: func(context.Context, p.Deliver) (string, error) {
				if calls.Add(1) == 1 {
					e := &DeliveryError{Code: p.CodeBadRequest, Message: "temporary conflict"}
					if tc.uncached {
						return "", fmt.Errorf("service refusal: %w", UncachedDeliveryFailure(e))
					}
					return "", e
				}
				return "sent", nil
			}})
			h.send(request("d"))
			if f, ok := h.next().(*p.DeliveryFailed); !ok || f.ID != "d" || f.Error.Code != p.CodeBadRequest {
				t.Fatal(f)
			}
			h.send(request("d"))
			frame := h.next()
			if tc.uncached {
				if d, ok := frame.(*p.Delivered); !ok || d.MessageID != "sent" || calls.Load() != 2 {
					t.Fatal(frame, calls.Load())
				}
				// An ordinary completed delivery still uses the SDK's cache.
				h.send(request("d"))
				if d, ok := h.next().(*p.Delivered); !ok || d.MessageID != "sent" || calls.Load() != 2 {
					t.Fatal(d, calls.Load())
				}
			} else if f, ok := frame.(*p.DeliveryFailed); !ok || f.Error.Code != p.CodeBadRequest || calls.Load() != 1 {
				t.Fatal(frame, calls.Load())
			}
		})
	}
}
