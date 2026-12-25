package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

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
	data := []byte("private data")
	id, rev := uuid.NewString(), uuid.NewString()
	prefix := "/sync/reports/" + id
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("CF-Access-Client-Id") != "client" || r.Header.Get("CF-Access-Client-Secret") != "secret" {
			t.Error("missing credentials")
		}
		if strings.HasPrefix(r.URL.Path, prefix) && r.Header.Get("If-Match") != `"`+rev+`"` {
			w.WriteHeader(412)
			return
		}
		status := func(want map[string]string, status string) {
			var body map[string]string
			if r.Method != "POST" || r.Header.Get("Content-Type") != "application/json" || json.NewDecoder(r.Body).Decode(&body) != nil || !maps.Equal(body, want) {
				t.Error("bad request", r.URL.Path, body)
			}
			json.NewEncoder(w).Encode(map[string]string{"revision": uuid.NewString(), "status": status})
		}
		switch r.URL.EscapedPath() {
		case "/sync/reports":
			if r.URL.Query().Has("after") {
				http.Redirect(w, r, "/wrong", 302)
				return
			}
			json.NewEncoder(w).Encode(map[string]any{"items": []any{map[string]any{
				"id": id, "ref": "#1", "reporter": "one", "revision": rev, "status": "received", "missing": 1, "received": time.Now(),
			}}})
		case prefix:
			json.NewEncoder(w).Encode(map[string]any{
				"id": id, "revision": rev, "status": "received",
				"markdown": "---\nsubject: Hidden\n---\nfeedback\nsecret=abc",
				"files": []any{
					map[string]any{"path": "attachments/privateName #1.txt", "size": len(data), "sha256": fmt.Sprintf("%x", sha256.Sum256(data))},
					map[string]any{"path": "data/system.json", "size": 2, "sha256": "x"},
					map[string]any{"path": "attachments/late.txt", "size": 2, "sha256": "x", "missing": true},
				},
				"messages": []any{
					map[string]any{"from": "team", "text": "Which?"},
					map[string]any{"id": "reply", "from": "reporter", "text": "Dashboard\npassword=xyz", "files": []any{
						map[string]any{"path": "attachments/privateName #1.txt", "size": 5, "sha256": fmt.Sprintf("%x", sha256.Sum256([]byte("added")))},
					}},
				},
			})
		case prefix + "/files/attachments%2FprivateName%20%231.txt":
			w.Write(data)
		case prefix + "/messages/reply/files/attachments%2FprivateName%20%231.txt":
			w.Write([]byte("added"))
		case prefix + "/messages":
			status(map[string]string{"text": "Which screen?"}, "needs_info")
		case prefix + "/status":
			status(map[string]string{"status": "resolved"}, "resolved")
		default:
			t.Error("unexpected request", r.URL.Path)
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	var out bytes.Buffer
	run := func(args ...string) error {
		out.Reset()
		return relay{origin: server.URL, id: "client", secret: "secret"}.command(t.Context(), args, strings.NewReader("Which screen?"), &out)
	}
	if err := run("list"); err != nil || !strings.Contains(out.String(), id) {
		t.Fatal(err, out.String())
	}
	if run("list", rev) == nil {
		t.Fatal("accepted redirect")
	}
	if run("read", id, uuid.NewString()) == nil {
		t.Fatal("stale snapshot")
	}
	if err := run("read", id, rev); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"feedback", "Dashboard", `"index":3,"kind":"text","size":2,"missing":true`, `"kind":"unsupported"`, `"index":4,"kind":"text","size":5`, `"files":[4]`} {
		if !strings.Contains(out.String(), want) {
			t.Error("missing", want, out.String())
		}
	}
	for _, secret := range []string{"xyz", "abc", "private", "Hidden"} {
		if strings.Contains(out.String(), secret) {
			t.Error("showed", secret)
		}
	}
	if err := run("preview", id, rev, "1"); err != nil || !strings.Contains(out.String(), "private data") {
		t.Fatal(err, out.String())
	}
	if err := run("preview", id, rev, "2"); err != nil || !strings.Contains(out.String(), "unreviewed collector") {
		t.Fatal(err, out.String())
	}
	if err := run("preview", id, rev, "4"); err != nil || !strings.Contains(out.String(), "added") {
		t.Fatal(err, out.String())
	}
	for _, index := range []string{"0", "3", "5", "x"} {
		if run("preview", id, rev, index) == nil {
			t.Error("previewed", index)
		}
	}
	dir := t.TempDir()
	if err := os.Chmod(dir, 0700); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(dir, "evidence")
	download := func() error { return run("download", id, rev, "1", file) }
	if err := download(); err != nil {
		t.Fatal(err)
	}
	if got, err := os.ReadFile(file); err != nil || !bytes.Equal(got, data) {
		t.Fatal("bad download")
	}
	if download() == nil {
		t.Fatal("overwrote output")
	}
	if err := run("ask", id, rev); err != nil {
		t.Fatal(err)
	}
	if run("status", id, uuid.NewString(), "resolved") == nil || run("status", id, rev, "done") == nil {
		t.Fatal("bad edit")
	}
	if err := run("status", id, rev, "resolved"); err != nil {
		t.Fatal(err)
	}
}
