package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
)

func TestRelayCredentials(t *testing.T) {
	file := filepath.Join(t.TempDir(), "sync.env")
	const valid = "export CF_ACCESS_CLIENT_ID='fake'\nCF_ACCESS_CLIENT_SECRET=\"mock=\"\n"
	if err := os.WriteFile(file, []byte(valid), 0600); err != nil {
		t.Fatal(err)
	}
	if got, err := loadRelayCredentials(file); err != nil || got.id != "fake" || got.secret != "mock=" {
		t.Fatal("expected literal settings", err)
	}
	for _, bad := range []string{"", valid + "CF_ACCESS_CLIENT_ID=fake", valid + "malformed", strings.Replace(valid, "fake", "$(echo)", 1)} {
		if err := os.WriteFile(file, []byte(bad), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := loadRelayCredentials(file); err == nil {
			t.Fatal("expected error")
		}
	}
	if err := os.WriteFile(file, []byte(valid), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(file, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := loadRelayCredentials(file); err == nil {
		t.Fatal("accepted public credentials")
	}
}

func TestTracker(t *testing.T) {
	ctx := context.Background()
	draft := legacy.NewDraft("feedback\nsecret=abc")
	data := []byte("private data")
	if err := draft.Attach("privateName", "text/plain", "file", data); err != nil {
		t.Fatal(err)
	}
	m := draft.Manifest
	a := m.Artifacts[0]
	rev := uuid.New()
	id := m.ID.String()
	prefix := "/sync/submissions/" + id
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("CF-Access-Client-Id") != "client" || r.Header.Get("CF-Access-Client-Secret") != "secret" {
			t.Error("missing credentials")
		}
		if strings.HasPrefix(r.URL.Path, prefix) && r.Header.Get("If-Match") != `"`+rev.String()+`"` {
			w.WriteHeader(412)
			return
		}
		switch r.URL.Path {
		case "/sync/reports":
			if r.URL.Query().Has("after") {
				http.Redirect(w, r, "/wrong", 302)
				return
			}
			json.NewEncoder(w).Encode(trackerPage{Items: []trackerItem{{
				trackerStatus: trackerStatus{Revision: rev, Status: "received"},
				ID:            m.ID, Received: time.Now(),
			}}})
		case prefix:
			json.NewEncoder(w).Encode(map[string]any{
				"id":        m.ID,
				"revision":  rev,
				"status":    "received",
				"manifest":  m,
				"transfers": []legacy.Transfer{{ID: a.ID, Offset: a.Size, Complete: true}},
				"requests":  []map[string]string{{"id": uuid.NewString(), "question": "Which screen?", "reply": "Dashboard\npassword=xyz"}},
			})
		case prefix + "/" + a.Path():
			w.Write(data)
		case prefix + "/requests":
			var body map[string]string
			if r.Method != "POST" || json.NewDecoder(r.Body).Decode(&body) != nil || body["question"] != "Which screen?" {
				t.Error("bad request")
			}
			json.NewEncoder(w).Encode(map[string]any{
				"revision": uuid.New(), "status": "needs_info", "requestId": uuid.New(),
			})
		case prefix + "/status":
			var body map[string]string
			if r.Method != "POST" || r.Header.Get("Content-Type") != "application/json" || json.NewDecoder(r.Body).Decode(&body) != nil || body["status"] != "resolved" {
				t.Error("bad status request")
			}
			json.NewEncoder(w).Encode(trackerStatus{Revision: uuid.New(), Status: "resolved"})
		default:
			t.Error("unexpected request", r.URL.Path)
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	c := legacy.Client{Origin: server.URL, HTTP: syncHTTP()}
	c.HTTP.Transport = relayTransport{origin: server.URL, id: "client", secret: "secret"}
	var out bytes.Buffer
	run := func(args ...string) error {
		out.Reset()
		return trackerCommand(ctx, c, args, strings.NewReader("Which screen?"), &out)
	}
	if err := run("list"); err != nil || !strings.Contains(out.String(), id) {
		t.Fatal(err, out.String())
	}
	if run("list", rev.String()) == nil {
		t.Fatal("accepted redirect")
	}
	if run("read", id, uuid.NewString()) == nil {
		t.Fatal("stale snapshot")
	}
	if err := run("read", id, rev.String()); err != nil || !strings.Contains(out.String(), "feedback") || !strings.Contains(out.String(), "Dashboard") || strings.Contains(out.String(), "xyz") || strings.Contains(out.String(), "abc") || strings.Contains(out.String(), "private") {
		t.Fatal(err, out.String())
	}
	if err := run("preview", id, rev.String(), a.ID.String()); err != nil || !strings.Contains(out.String(), "private data") {
		t.Fatal(err, out.String())
	}
	dir := t.TempDir()
	if err := os.Chmod(dir, 0700); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(dir, "evidence")
	download := func() error { return run("download", id, rev.String(), a.ID.String(), file) }
	if err := download(); err != nil {
		t.Fatal(err)
	}
	if got, err := os.ReadFile(file); err != nil || !bytes.Equal(got, data) {
		t.Fatal("bad download")
	}
	if download() == nil {
		t.Fatal("overwrote output")
	}
	if err := run("ask", id, rev.String()); err != nil {
		t.Fatal(err)
	}
	if run("status", id, uuid.NewString(), "resolved") == nil {
		t.Fatal("stale edit")
	}
	if err := run("status", id, rev.String(), "resolved"); err != nil {
		t.Fatal(err)
	}
}
