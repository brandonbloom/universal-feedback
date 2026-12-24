package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestMCPOrigin(t *testing.T) {
	for _, address := range []string{"", "file:///tmp", "https://user:pass@example.org", "https://example.org/?secret", "https://example.org/path", "http://example.org"} {
		if _, err := feedbackServer(address, 1); err == nil {
			t.Errorf("accepted %q", address)
		}
	}
}

// The receiver's own words never reach the model, except its name and privacy text.
const canary = "untrusted-receiver-text"

// fakeReceiver fails the first delivery after storing it.
type fakeReceiver struct {
	url, visibility string
	offline         bool
	posts           [][]byte
	read            int
}

func (f *fakeReceiver) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	switch {
	case f.offline:
		w.WriteHeader(503)
	case r.URL.Path == "/.well-known/ufb.json":
		fmt.Fprintf(w, `{"name": "Board", "visibility": %q, "send": {"url": "/in"}, "tracker": {"reports": "/reports"}}`, f.visibility)
	case r.Method == "POST":
		data, _ := io.ReadAll(r.Body)
		f.posts = append(f.posts, data)
		if len(f.posts) == 1 {
			w.WriteHeader(502)
			return
		}
		fmt.Fprintf(w, `{"ref": %q, "report": "/reports/x", "page": "/x"}`, canary)
	default:
		f.read++
		sent, _ := ufb.ParseMarkdown(f.posts[len(f.posts)-1])
		id := sent.Field("id")
		if f.read == 2 {
			id = ufb.NewID()
		}
		fmt.Fprintf(w, `{"report": "x", "id": %q, "received": "2026-12-20T00:00:00Z", "status": %q, "messages": [{"time": "2026-12-20T00:00:00Z", "from": "team", "text": %q}]}`, id, canary, canary)
	}
}

func TestMCPSession(t *testing.T) {
	fake := &fakeReceiver{visibility: "private", offline: true}
	receiver := httptest.NewServer(fake)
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
	session, err := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "1"}, nil).Connect(ctx, ct, nil)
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
	draft := func(message string) draftKey {
		t.Helper()
		return draftKey{ID: call("draft", draftInput{Message: message, Subject: "Sort / Reset"}, false)["draft_id"].(string)}
	}

	key := draft("sample@example.test")
	call("draft", draftInput{Message: "two"}, true)
	export := call("export", key, false)
	data, err := base64.StdEncoding.DecodeString(export["dataBase64"].(string))
	if err != nil || export["filename"] != "sort-reset.ufb" {
		t.Fatal(export, err)
	}
	r, err := ufb.ParseBundle(bytes.NewReader(data), int64(len(data)), 1<<20)
	if err != nil || r.Field("id") != key.ID || r.Message != "sample@example.test" {
		t.Fatal(r, err)
	}
	call("send", key, true)
	fake.offline = false
	call("send", key, true) // The destination was never shown.
	shown := call("review", key, false)
	if to := shown["destination"].(map[string]any); to["send"] != receiver.URL+"/in" || to["visibility"] != "private" {
		t.Fatal(to)
	}
	if len(shown["reviewFlags"].(map[string]any)) == 0 {
		t.Fatal("missing email warning")
	}
	fake.visibility = "public"
	call("send", key, true) // It isn't what the reporter approved.
	if len(fake.posts) != 0 {
		t.Fatal("sent without approval")
	}
	call("review", key, false)
	call("send", key, true)
	if sent := call("send", key, false); sent["page"] != receiver.URL+"/x" || sent["canFollow"] != true {
		t.Fatal(sent)
	}
	if !bytes.Equal(fake.posts[0], fake.posts[1]) {
		t.Error("retry changed the report")
	}
	call("send", key, true)
	if got := call("read", reportKey{ID: key.ID}, false); got["messageCount"] != 1.0 {
		t.Fatal(got)
	}
	call("read", reportKey{ID: key.ID}, true)

	next := draft("ok")
	call("send", next, false)
	call("read", reportKey{ID: key.ID}, true) // Only recent reports stay readable.
	call("read", reportKey{ID: next.ID}, false)

	discard := draft("discard me")
	call("discard", discard, false)
	for _, name := range []string{"review", "export", "send", "discard"} {
		call(name, discard, true)
	}
	if len(fake.posts) != 3 {
		t.Fatalf("sent %d times", len(fake.posts))
	}
}

func TestBundleFilename(t *testing.T) {
	d := ufb.NewDraft("Never use this private note")
	prefix, id := strings.Repeat("x", 47), d.Fields["id"]
	for subject, want := range map[string]string{
		"../../Sort / Reset: 42!": "sort-reset-42.ufb",
		prefix + " remaining":     prefix + ".ufb",
		"":                        id + ".ufb",
		"📷":                       id + ".ufb",
		"cOm1":                    id + ".ufb",
		"LPT9":                    id + ".ufb",
		"NUL":                     id + ".ufb",
	} {
		d.Fields["subject"] = subject
		if got := bundleFilename(d); got != want {
			t.Errorf("subject %q: got %q, want %q", subject, got, want)
		}
	}
}
