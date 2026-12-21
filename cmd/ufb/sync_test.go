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
	"sync/atomic"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/google/uuid"
)

func TestSync(t *testing.T) {
	t.Setenv("CF_ACCESS_CLIENT_ID", "client")
	t.Setenv("CF_ACCESS_CLIENT_SECRET", "secret")
	ctx := context.Background()
	dir := t.TempDir()
	store, err := receiver.Open(filepath.Join(dir, "reports.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	var badRead atomic.Bool
	local := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("CF-Access-Client-Secret") != "" || r.Header.Get("CF-Access-Client-Id") != "" {
			t.Error("local credential leak")
		}
		if r.Method == "GET" && strings.Contains(r.URL.Path, "/artifacts/") && badRead.Load() {
			w.Write([]byte("wrong"))
			return
		}
		store.ServeHTTP(w, r)
	}))
	defer local.Close()

	draft := ufb.NewDraft("mobile")
	data := bytes.Repeat([]byte("x"), ufb.ChunkSize+1)
	if err := draft.Attach("sample.txt", "text/plain", "file", data); err != nil {
		t.Fatal(err)
	}
	m := draft.Manifest
	part := m.Artifacts[0]
	item := syncItem{
		ID:       m.ID,
		Subject:  strings.Repeat("a", 64),
		Revision: uuid.New(),
	}
	text := ufb.NewDraft("text only").Manifest
	textPath := "/sync/submissions/" + text.ID.String()
	var badSource atomic.Bool
	var acks atomic.Int32
	var redirect atomic.Bool
	var followed atomic.Bool
	relay := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("CF-Access-Client-Id") != "client" || r.Header.Get("CF-Access-Client-Secret") != "secret" {
			t.Error("missing service credentials")
		}
		prefix := "/sync/submissions/" + m.ID.String()
		if strings.HasPrefix(r.URL.Path, "/sync/submissions/") && r.Header.Get("If-Match") != `"`+item.Revision.String()+`"` {
			w.WriteHeader(412)
			return
		}
		switch r.URL.Path {
		case textPath:
			json.NewEncoder(w).Encode(ufb.Submission{
				Receipt: ufb.Receipt{
					ID:       text.ID,
					Received: "2026-12-21T00:00:00Z",
				},
				Manifest: text,
			})
		case textPath + "/ack":
			w.WriteHeader(204)
		case "/sync/pending":
			if redirect.Load() {
				http.Redirect(w, r, "/sync/forbidden", 302)
				return
			}
			// A failing item must not block later reports in this page.
			json.NewEncoder(w).Encode(map[string]any{"items": []syncItem{
				{ID: uuid.New(), Subject: item.Subject},
				item,
			}})
		case "/sync/forbidden":
			followed.Store(true)
		case prefix:
			json.NewEncoder(w).Encode(ufb.Submission{
				Receipt: ufb.Receipt{
					ID:       m.ID,
					Received: "2026-12-21T00:00:00Z",
				},
				Manifest: m,
				Transfers: []ufb.Transfer{{
					ID:       part.ID,
					Offset:   part.Size,
					Complete: true,
				}},
			})
		case prefix + "/" + part.Path():
			if badSource.Load() {
				w.Write(bytes.Repeat([]byte("y"), len(data)))
				return
			}
			w.Write(data)
		case prefix + "/ack":
			if r.Method != "POST" {
				t.Error("unexpected method")
			}
			if acks.Add(1) == 1 {
				w.WriteHeader(503)
				return
			}
			w.WriteHeader(204)
		default:
			w.WriteHeader(404)
		}
	}))
	defer relay.Close()

	state := filepath.Join(dir, "state")
	s, err := newRelaySync(relay.URL, local.URL, state, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.local.Submit(ctx, ufb.Manifest{
		ID:      m.ID,
		Version: ufb.Version,
		Message: "unrelated",
	}); err != nil {
		t.Fatal(err)
	}
	redirect.Store(true)
	if _, err := s.pull(ctx, false); err == nil || followed.Load() {
		t.Fatal("followed redirect")
	}
	redirect.Store(false)
	badSource.Store(true)
	if err := s.importOne(ctx, item); err == nil {
		t.Fatal("accepted corrupt relay data")
	}
	if _, err := s.local.Read(ctx, item.localID()); err == nil {
		t.Fatal("declared corrupt report locally")
	}
	badSource.Store(false)
	badRead.Store(true)
	if err := s.importOne(ctx, item); err == nil || acks.Load() != 0 {
		t.Fatal("acknowledged corrupt local bytes")
	}
	badRead.Store(false)
	if err := s.importOne(ctx, item); err == nil || acks.Load() != 1 {
		t.Fatal("lost failed acknowledgment")
	}
	if n, err := s.pull(ctx, true); n != 2 || err == nil || acks.Load() != 2 {
		t.Fatal(n, err, acks.Load())
	}
	list, err := s.local.History(ctx)
	if err != nil || len(list) != 2 {
		t.Fatal(len(list), err)
	}
	saved, err := s.local.Read(ctx, item.localID())
	if err != nil || saved.Manifest.Message != "mobile" {
		t.Fatal(err)
	}
	q := feedbackQueue{client: s.local, dir: dir}
	if v, err := q.classify(saved); err != nil || v.Status != "unverified" || v.Message != "" {
		t.Fatal("unexpected trust", err)
	}
	entry := filepath.Join(state, item.localID().String()+".json")
	verify, err := os.ReadFile(entry)
	var got syncItem
	if err != nil || json.Unmarshal(verify, &got) != nil || got != item {
		t.Fatal("missing provenance", err)
	}
	info, err := os.Stat(entry)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatal("unexpected state permissions")
	}
	plain := item
	plain.ID = text.ID
	if err := s.importOne(ctx, plain); err != nil {
		t.Fatal(err)
	}
	if read, err := s.local.Read(ctx, plain.localID()); err != nil || read.Manifest.Message != "text only" {
		t.Fatal("missing text report", err)
	}
	plain.Revision = uuid.New()
	if err := s.importOne(ctx, plain); err == nil {
		t.Fatal("accepted stale revision")
	}
	other := item
	other.Subject = strings.Repeat("b", 64)
	if other.localID() == item.localID() {
		t.Fatal("cross-reporter collision")
	}
}

func TestSyncConfig(t *testing.T) {
	t.Setenv("CF_ACCESS_CLIENT_ID", "client")
	t.Setenv("CF_ACCESS_CLIENT_SECRET", "secret")
	state := filepath.Join(t.TempDir(), "state")
	const local = "http://127.0.0.1:1234"
	for _, bad := range []string{"https://example.org", "http://127.0.0.1:1234/test", "http://x@127.0.0.1:1234", "http://127.0.0.1:1234#frag"} {
		if _, err := newRelaySync(bad, local, state, ""); err == nil {
			t.Fatal("allowed token disclosure")
		}
		if _, err := newRelaySync(relayOrigin, bad, state, ""); err == nil {
			t.Fatal("allowed report disclosure")
		}
	}
	t.Setenv("CF_ACCESS_CLIENT_SECRET", "")
	if _, err := newRelaySync(relayOrigin, local, state, ""); err == nil {
		t.Fatal("missing credentials")
	}
}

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
