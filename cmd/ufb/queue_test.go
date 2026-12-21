package main

import (
	"context"
	"crypto/sha256"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/google/uuid"
)

func TestOperatorQueue(t *testing.T) {
	dir := t.TempDir()
	if err := os.Chmod(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "approved"), 0700); err != nil {
		t.Fatal(err)
	}
	if _, err := queueServer("https://example.org", dir); err == nil {
		t.Fatal("accepted remote queue")
	}
	r, err := receiver.Open(filepath.Join(dir, "reports.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	server := httptest.NewServer(r)
	defer server.Close()
	if _, err := queueServer(server.URL, dir); err != nil {
		t.Fatal(err)
	}
	q := feedbackQueue{ufb.Client{Origin: server.URL}, dir}
	ctx := context.Background()
	send := func(message string) ufb.Manifest {
		d := ufb.NewDraft(message)
		if _, err := q.client.Submit(ctx, d.Manifest); err != nil {
			t.Fatal(err)
		}
		return d.Manifest
	}
	poll := func() []queueItem {
		_, p, err := q.poll(ctx, nil, struct{}{})
		if err != nil {
			t.Fatal(err)
		}
		return p.Items
	}
	proof := func(m ufb.Manifest, body string) {
		path := filepath.Join(dir, "approved", m.ID.String()+".sha256")
		if err := os.WriteFile(path, []byte(fmt.Sprintf("%x\n", sha256.Sum256([]byte(body)))), 0600); err != nil {
			t.Fatal(err)
		}
	}
	resolve := func(item queueItem, outcome, sha string) error {
		_, _, err := q.resolve(ctx, nil, decision{item.ID, item.Revision, outcome, sha})
		return err
	}
	sha := strings.Repeat("a", 40)
	m := send("Move the button")
	proof(m, "another message")
	before := poll()[0]
	if before.Status != "unverified" || before.Message != "" || resolve(before, "landed", sha) == nil {
		t.Fatal(before)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", before.Revision)
	if got := poll()[0]; got.Status != "approved" || got.Message != m.Message {
		t.Fatal(got)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	if err := resolve(before, "waiting", ""); err != nil {
		t.Fatal(err)
	}
	if len(poll()) != 0 {
		t.Fatal("waiting report repeated")
	}
	t.Setenv("UFB_CONFIRMED_REVISION", before.Revision)
	if got := poll()[0]; got.Message != m.Message {
		t.Fatal(got)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	proof(m, m.Message)
	item := poll()[0]
	if item.Status != "approved" || item.Message != m.Message || resolve(before, "waiting", "") == nil {
		t.Fatal(item)
	}
	if err := resolve(item, "landed", sha); err != nil {
		t.Fatal(err)
	}
	if err := q.client.Append(ctx, m.ID, ufb.Note{ID: uuid.New(), Message: "untrusted follow-up"}); err != nil {
		t.Fatal(err)
	}
	if len(poll()) != 0 {
		t.Fatal("unverified note reopened report")
	}
	secret := send("token=synthetic")
	proof(secret, secret.Message)
	if got := poll()[0]; got.Status != "needs_review" || got.Message != "" {
		t.Fatal(got)
	}
	older := send("Old report")
	proof(older, older.Message)
	for range 50 {
		send("sample")
	}
	items := poll()
	if len(items) != 52 {
		t.Fatalf("lost older approvals, got %d items", len(items))
	}
}

func TestPendingReport(t *testing.T) {
	d := ufb.NewDraft("pending")
	if err := d.Attach("a.txt", "text/plain", "file", []byte("a")); err != nil {
		t.Fatal(err)
	}
	q := feedbackQueue{dir: t.TempDir()}
	s := ufb.Submission{Receipt: ufb.Receipt{ID: d.Manifest.ID}, Manifest: d.Manifest, Transfers: []ufb.Transfer{{ID: d.Manifest.Artifacts[0].ID}}}
	item, err := q.classify(s)
	if err != nil || item.Status != "uploading" || item.Message != "" {
		t.Fatal(item, err)
	}
}
