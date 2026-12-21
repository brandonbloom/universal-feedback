package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestMCPOrigin(t *testing.T) {
	for _, origin := range []string{"", "file:///tmp", "https://user:pass@example.org", "https://example.org/?secret", "https://example.org/path", "http://example.org"} {
		if _, err := feedbackServer(origin, 1); err == nil {
			t.Errorf("accepted %q", origin)
		}
	}
}

func TestMCPSession(t *testing.T) {
	const canary = "untrusted-receiver-text"
	var calls atomic.Int32
	var first atomic.Value
	receiver := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := calls.Add(1)
		w.Header().Set("Content-Type", "application/json")
		if r.Method == "POST" {
			data, err := io.ReadAll(r.Body)
			if err != nil {
				t.Error(err)
				return
			}
			m, err := ufb.ParseManifest(data)
			if err != nil {
				t.Error(err)
				return
			}
			received := "2026-12-20T00:00:00Z"
			if n == 1 {
				first.Store(data)
				received = canary
			}
			if n == 2 && !bytes.Equal(first.Load().([]byte), data) {
				t.Error("retry changed the manifest")
			}
			json.NewEncoder(w).Encode(ufb.Receipt{ID: m.ID, Received: received})
			return
		}
		id, err := uuid.Parse(filepath.Base(r.URL.Path))
		if err != nil {
			t.Error(err)
			return
		}
		m := ufb.NewDraft(canary).Manifest
		m.ID = id
		if n == 6 {
			m.ID = uuid.New()
		}
		json.NewEncoder(w).Encode(ufb.Submission{Manifest: m, Receipt: ufb.Receipt{ID: id, Received: "2026-12-20T00:00:00Z"}, Notes: []ufb.Note{{ID: uuid.New(), Message: canary}}, Transfers: []ufb.Transfer{}})
	}))
	defer receiver.Close()
	ctx := t.Context()
	server, err := feedbackServer(receiver.URL, 1)
	if err != nil {
		t.Fatal(err)
	}
	ct, st := mcp.NewInMemoryTransports()
	ss, err := server.Connect(ctx, st, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ss.Close()
	client := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "1"}, nil)
	session, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	call := func(name string, args any, fail bool) map[string]any {
		t.Helper()
		result, err := session.CallTool(ctx, &mcp.CallToolParams{Name: name + "_feedback", Arguments: args})
		if err != nil {
			t.Fatal(err)
		}
		raw, err := json.Marshal(result)
		if err != nil || result.IsError != fail || strings.Contains(string(raw), canary) {
			t.Fatalf("%s: %s (%v)", name, raw, err)
		}
		if fail {
			return nil
		}
		return result.StructuredContent.(map[string]any)
	}
	draft := func(message string) string {
		t.Helper()
		d := call("draft", draftInput{Message: message}, false)
		if d["receiver"] != receiver.URL {
			t.Fatal(d)
		}
		return d["manifest"].(map[string]any)["id"].(string)
	}
	key := draftKey{ID: draft("sample@example.test")}
	call("draft", draftInput{Message: "two"}, true)
	export := call("export", key, false)
	data, err := base64.StdEncoding.DecodeString(export["dataBase64"].(string))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "report.ufb")
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	bundle, err := ufb.OpenBundle(path)
	if err != nil {
		t.Fatal(err)
	}
	defer bundle.Close()
	if bundle.Manifest().ID.String() != key.ID || calls.Load() != 0 {
		t.Fatal("local actions contacted receiver or changed ID")
	}
	call("send", key, true)
	if len(call("review", key, false)["reviewFlags"].([]any)) == 0 {
		t.Fatal("missing email warning")
	}
	call("send", key, false)
	call("send", key, true)
	read := func(id string) any {
		return call("read", reportKey{ID: id}, false)["manifest"].(map[string]any)["message"]
	}
	if read(key.ID) != nil {
		t.Fatal("flagged text echoed")
	}
	next := draftKey{ID: draft("ok")}
	call("send", next, false)
	call("read", reportKey{ID: key.ID}, true)
	if read(next.ID) != "ok" {
		t.Fatal("missing local echo")
	}
	call("read", reportKey{ID: next.ID}, true)
	discard := draftKey{ID: draft("discard me")}
	call("discard", discard, false)
	for _, name := range []string{"review", "export", "send", "discard"} {
		call(name, discard, true)
	}
	if calls.Load() != 6 {
		t.Fatalf("unexpected request count %d", calls.Load())
	}
}
