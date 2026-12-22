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
	"github.com/brandonbloom/universal-feedback/sink"
)

func serveQueue(t *testing.T, dir string) feedbackQueue {
	t.Helper()
	store, err := sink.OpenStore(filepath.Join(dir, "feedback"))
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(&receiver.Receiver{Feedback: &sink.Handler{Store: store, Tracker: true}})
	t.Cleanup(server.Close)
	return feedbackQueue{origin: server.URL, dir: dir}
}

// submit sends a draft and gives the ID that the receiver keeps it under.
func submit(t *testing.T, q feedbackQueue, d *ufb.Draft) string {
	t.Helper()
	report, err := d.Report()
	if err != nil {
		t.Fatal(err)
	}
	site, err := ufb.Client{}.Discover(t.Context(), q.origin)
	if err != nil {
		t.Fatal(err)
	}
	sent, err := ufb.Client{}.Send(t.Context(), site, report)
	if err != nil {
		t.Fatal(err)
	}
	return filepath.Base(sent.Report)
}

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
	q := serveQueue(t, dir)
	if _, err := queueServer(q.origin, dir); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	send := func(message string) string { return submit(t, q, ufb.NewDraft(message)) }
	poll := func() []queueItem {
		_, p, err := q.poll(ctx, nil, struct{}{})
		if err != nil {
			t.Fatal(err)
		}
		return p.Items
	}
	proof := func(id, body string) {
		path := filepath.Join(dir, "approved", id+".sha256")
		if err := os.WriteFile(path, []byte(fmt.Sprintf("%x\n", sha256.Sum256([]byte(body)))), 0600); err != nil {
			t.Fatal(err)
		}
	}
	resolve := func(item queueItem, outcome, sha string) error {
		_, _, err := q.resolve(ctx, nil, decision{item.ID, item.Revision, outcome, sha})
		return err
	}
	sha := strings.Repeat("a", 40)
	const message = "Move the button"
	id := send(message)
	proof(id, "another message")
	before := poll()[0]
	if before.Status != "unverified" || before.Message != "" || resolve(before, "landed", sha) == nil {
		t.Fatal(before)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", before.Revision)
	if got := poll()[0]; got.Status != "approved" || got.Message != message {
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
	if got := poll()[0]; got.Message != message {
		t.Fatal(got)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	proof(id, message)
	item := poll()[0]
	if item.Status != "approved" || item.Message != message || resolve(before, "waiting", "") == nil {
		t.Fatal(item)
	}
	if err := resolve(item, "landed", sha); err != nil {
		t.Fatal(err)
	}
	if err := (ufb.Client{}).Reply(ctx, q.address(id), draftOf(t, "untrusted follow-up")); err != nil {
		t.Fatal(err)
	}
	if len(poll()) != 0 {
		t.Fatal("unverified note reopened report")
	}
	secret := send("token=synthetic")
	proof(secret, "token=synthetic")
	if got := poll()[0]; got.Status != "needs_review" || got.Message != "" {
		t.Fatal(got)
	}
	proof(send("Old report"), "Old report")
	for range 50 {
		send("sample")
	}
	items := poll()
	if len(items) != 52 {
		t.Fatalf("lost older approvals, got %d items", len(items))
	}
}

func TestQueueLateFiles(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "approved"), 0700); err != nil {
		t.Fatal(err)
	}
	q := serveQueue(t, dir)
	site, err := ufb.Client{}.Discover(t.Context(), q.origin)
	if err != nil {
		t.Fatal(err)
	}
	poll := func() []queueItem {
		t.Helper()
		_, page, err := q.poll(t.Context(), nil, struct{}{})
		if err != nil {
			t.Fatal(err)
		}
		return page.Items
	}
	d := ufb.NewDraft("Move the button")
	d.Attach("private-name.log", []byte("ok\ntoken=hidden"))
	if err := d.AddData("system.json", []byte("{}")); err != nil {
		t.Fatal(err)
	}
	report, err := d.Report()
	if err != nil {
		t.Fatal(err)
	}
	site.Send.MaxBytes = 10 // The files follow the message.
	sent, err := ufb.Client{}.Send(t.Context(), site, report)
	if err != nil {
		t.Fatal(err)
	}
	item := poll()[0]
	if item.Status != "unverified" || item.Message != "" || item.Attachments != 2 {
		t.Fatal(item)
	}
	read := func(item queueItem, index int) evidenceResult {
		t.Helper()
		_, got, err := q.readEvidence(t.Context(), nil, evidenceInput{item.ID, item.Revision, index})
		if err != nil {
			t.Fatal(err)
		}
		return got
	}
	if read(item, 0).Kind != "withheld" {
		t.Fatal("unverified evidence returned")
	}
	proof := fmt.Sprintf("%x", sha256.Sum256([]byte(d.Message)))
	if err := os.WriteFile(filepath.Join(dir, "approved", item.ID+".sha256"), []byte(proof), 0600); err != nil {
		t.Fatal(err)
	}
	item = poll()[0]
	if item.Status != "approved" || item.Message != d.Message {
		t.Fatal(item)
	}
	if got := read(item, 1); got.Text != "ok\n[redacted]" {
		t.Fatal(got)
	}
	if got := read(item, 2); got.Reason != "unreviewed collector" {
		t.Fatal(got)
	}
	if err := (ufb.Client{}).Reply(t.Context(), sent.Report, draftOf(t, "untrusted follow-up")); err != nil {
		t.Fatal(err)
	}
	if got := poll()[0]; got.Notes != 1 || got.Revision != item.Revision {
		t.Fatal(got)
	}
	if _, _, err := q.resolve(t.Context(), nil, decision{item.ID, item.Revision, "landed", strings.Repeat("a", 40)}); err != nil {
		t.Fatal(err)
	}
	if len(poll()) != 0 {
		t.Fatal("finished report repeated")
	}
	if err := (ufb.Client{}).Remove(t.Context(), sent.Report); err != nil {
		t.Fatal(err)
	}
	if len(poll()) != 0 {
		t.Fatal("removed report returned")
	}
}

func draftOf(t *testing.T, message string) *ufb.Report {
	t.Helper()
	r, err := ufb.NewDraft(message).Report()
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func TestPendingReport(t *testing.T) {
	q := feedbackQueue{dir: t.TempDir()}
	item, err := q.classify(queueReport{id: ufb.NewID(), message: "pending"})
	if err != nil || item.Status != "uploading" || item.Message != "" {
		t.Fatal(item, err)
	}
}
