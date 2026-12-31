package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestPartsPreserveWhitespace(t *testing.T) {
	msg := outgoing{Type: "m.notice", Relates: &relation{}}
	msg.Relates.Reply.ID = "$original"
	for _, text := range []string{
		strings.Repeat(" ", 30000) + "start",
		strings.Repeat("界", 10000) + strings.Repeat("\n", 30000) + "end",
		strings.Repeat("x", 30000) + "\t ",
	} {
		parts, err := msg.parts(text)
		if err != nil {
			t.Fatal(err)
		}
		var joined strings.Builder
		for _, data := range parts {
			var part outgoing
			if len(data) > 60000 || json.Unmarshal(data, &part) != nil {
				t.Fatalf("invalid encoded event (%d bytes)", len(data))
			}
			if part.Type != msg.Type || part.Relates == nil || *part.Relates != *msg.Relates {
				t.Fatal("message type or reply metadata changed")
			}
			joined.WriteString(part.Body)
		}
		if joined.String() != text {
			t.Errorf("decoded %d bytes, want original %d bytes", joined.Len(), len(text))
		}
	}
}

func TestPartsRejectBlankMessage(t *testing.T) {
	for _, text := range []string{"", strings.Repeat(" ", 30000) + "\t\n"} {
		if _, err := (outgoing{}).parts(text); err == nil {
			t.Error("accepted a blank message")
		}
	}
}
