package main

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"

	p "github.com/cristiangirlea/harness/contracts/pluginproto"
)

func TestPositionCountsCRLFAndIgnoresIncompleteTail(t *testing.T) {
	d := directory{dir: t.TempDir()}
	path := filepath.Join(d.dir, "messages.jsonl")
	first := `{"id":"one","text":"first"}` + "\r\n"
	if err := os.WriteFile(path, []byte(first+`{"id":"two","text":"second"`), 0600); err != nil {
		t.Fatal(err)
	}
	msgs, err := d.Receive(t.Context())
	if err != nil || len(msgs) != 1 || msgs[0].ID != "one" {
		t.Fatal(msgs, err)
	}
	if err = d.Commit(t.Context(), "one"); err != nil {
		t.Fatal(err)
	}
	offset, err := d.position()
	if err != nil || offset != int64(len(first)) {
		t.Fatal(offset, err)
	}
	if err = d.Commit(t.Context(), "missing"); err == nil {
		t.Fatal("committed an unknown ID")
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal(err)
	}
	_, err = f.WriteString("}\n")
	if err = errors.Join(err, f.Close()); err != nil {
		t.Fatal(err)
	}
	msgs, err = d.Receive(t.Context())
	if err != nil || len(msgs) != 1 || msgs[0].ID != "two" {
		t.Fatal(msgs, err)
	}
}

func TestInvalidPositionStopsReceive(t *testing.T) {
	d := directory{dir: t.TempDir()}
	if err := os.WriteFile(filepath.Join(d.dir, "messages.jsonl"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	for _, pos := range []string{"-1", "broken", "999"} {
		if err := os.WriteFile(filepath.Join(d.dir, "position"), []byte(pos), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := d.Receive(t.Context()); err == nil {
			t.Fatal("accepted position", pos)
		}
	}
}

func TestEmptyDirectoryStopsOnCancel(t *testing.T) {
	d := directory{dir: t.TempDir()}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if _, err := d.Receive(ctx); !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
}

func TestButtonPressRecordMapsToAction(t *testing.T) {
	d := directory{dir: t.TempDir()}
	records := `{"id":"text","time":"2026-01-01T00:00:00Z","sender":{"id":"reader"},"chat":{"id":"room"},"text":"hello"}` + "\n" +
		`{"id":"press","time":"2026-01-01T00:00:01Z","sender":{"id":"reader"},"chat":{"id":"room"},"reply_to":"prompt","action":{"delivery_id":"delivery","button_id":"approve"}}` + "\n" +
		`{"id":"plain","time":"2026-01-01T00:00:02Z","sender":{"id":"reader"},"chat":{"id":"room"},"text":"after","action":null}` + "\n"
	if err := os.WriteFile(filepath.Join(d.dir, "messages.jsonl"), []byte(records), 0600); err != nil {
		t.Fatal(err)
	}
	msgs, err := d.Receive(t.Context())
	if err != nil || len(msgs) != 3 {
		t.Fatal(msgs, err)
	}
	if msgs[0].Action != nil || msgs[0].Text != "hello" || msgs[2].Action != nil || msgs[2].Text != "after" {
		t.Fatal("plain message changed:", msgs[0], msgs[2])
	}
	press := msgs[1]
	if press.ID != "press" || press.Action == nil || *press.Action != (p.Action{DeliveryID: "delivery", ButtonID: "approve"}) {
		t.Fatal(press)
	}
	if press.Text != "" || press.ReplyTo == nil || *press.ReplyTo != "prompt" || press.Chat.ID != "room" || press.Sender.ID != "reader" {
		t.Fatal(press)
	}
}

func TestMalformedButtonPressStopsReceive(t *testing.T) {
	head := `{"id":"press","chat":{"id":"room"},"sender":{"id":"reader"},"action":`
	for _, action := range []string{
		`"approve"`,
		`["delivery","approve"]`,
		`{}`,
		`{"delivery_id":"delivery"}`,
		`{"button_id":"approve"}`,
		`{"delivery_id":"","button_id":"approve"}`,
		`{"delivery_id":"delivery","button_id":""}`,
		`{"delivery_id":"delivery","buton_id":"approve"}`,
		`{"delivery_id":"delivery","button_id":"approve","label":"Approve"}`,
		`{"delivery_id":7,"button_id":"approve"}`,
	} {
		d := directory{dir: t.TempDir()}
		path := filepath.Join(d.dir, "messages.jsonl")
		if err := os.WriteFile(path, []byte(`{"id":"before","text":"x"}`+"\n"+head+action+"}\n"), 0600); err != nil {
			t.Fatal(err)
		}
		if msgs, err := d.Receive(t.Context()); err == nil {
			t.Fatalf("accepted action %s: %v", action, msgs)
		}
		if _, err := os.Stat(filepath.Join(d.dir, "position")); !errors.Is(err, os.ErrNotExist) {
			t.Fatalf("action %s moved the position: %v", action, err)
		}
	}
}

func TestDuplicateInBatchCommitsInOrder(t *testing.T) {
	d := directory{dir: t.TempDir()}
	a, b := `{"id":"a","text":"a"}`+"\n", `{"id":"b","text":"b"}`+"\n"
	records := a + b + a
	if err := os.WriteFile(filepath.Join(d.dir, "messages.jsonl"), []byte(records), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := d.Receive(t.Context()); err != nil {
		t.Fatal(err)
	}
	for _, step := range []struct {
		id     string
		offset int
	}{{"a", len(a)}, {"b", len(records)}} {
		if err := d.Commit(t.Context(), step.id); err != nil {
			t.Fatal(err)
		}
		if pos, err := d.position(); err != nil || pos != int64(step.offset) {
			t.Fatalf("commit %s: %d, %v; want %d", step.id, pos, err, step.offset)
		}
	}
}

func TestRecordRequiresTextOrPress(t *testing.T) {
	for _, record := range []string{
		`{"id":"empty"}`,
		`{"id":"null","action":null}`,
		`{"id":"both","text":"yes","action":{"delivery_id":"d","button_id":"approve"}}`,
	} {
		d := directory{dir: t.TempDir()}
		if err := os.WriteFile(filepath.Join(d.dir, "messages.jsonl"), []byte(record+"\n"), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := d.Receive(t.Context()); err == nil {
			t.Errorf("accepted %s", record)
		}
	}
}

func TestActionKeys(t *testing.T) {
	const press = `{"delivery_id":"d","button_id":"b"}`
	for _, fields := range []string{
		`"action":{"delivery_id":"d","delivery_id":"other","button_id":"b"}`,
		`"action":{"delivery_id":"d","button_id":"b","button\u005fid":"other"}`,
		`"action":{"DELIVERY_ID":"d","button_id":"b"}`,
		`"action":{"delivery_id":"d","Button_ID":"b"}`,
		`"action":` + press + `,"action":` + press,
		`"action":null,"Action":` + press,
		`"text":"hello","action":` + press + `,"action":null`,
	} {
		if _, err := decodeRecord([]byte(`{"id":"press",` + fields + `}`)); err == nil {
			t.Errorf("accepted %s", fields)
		}
	}
	if _, err := decodeRecord([]byte(`{"text":"hello","extra":1,"extra":2}`)); err != nil {
		t.Fatal(err)
	}
}
