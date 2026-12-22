package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/brandonbloom/universal-feedback/sink"
	"github.com/google/uuid"
)

// openReceiver starts an inbox that takes reports in both formats.
func openReceiver(t *testing.T, db string) *receiver.Receiver {
	t.Helper()
	r, err := receiver.Open(db, nil)
	if err != nil {
		t.Fatal(err)
	}
	store, err := sink.OpenStore(filepath.Join(filepath.Dir(db), "feedback"))
	if err != nil {
		t.Fatal(err)
	}
	r.Feedback = &sink.Handler{Store: store, Tracker: true, Origins: receiver.DocsOrigins}
	return r
}

func classifyOlder(q feedbackQueue, s legacy.Submission) (queueItem, error) {
	r, err := q.older(s)
	if err != nil {
		return queueItem{}, err
	}
	return q.classify(r)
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
	r := openReceiver(t, filepath.Join(dir, "reports.db"))
	defer r.Close()
	server := httptest.NewServer(r)
	defer server.Close()
	if _, err := queueServer(server.URL, dir); err != nil {
		t.Fatal(err)
	}
	q := newQueue(server.URL, dir)
	ctx := context.Background()
	send := func(message string) legacy.Manifest {
		d := legacy.NewDraft(message)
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
	proof := func(m legacy.Manifest, body string) {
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
	if err := q.client.Append(ctx, m.ID, legacy.Note{ID: uuid.New(), Message: "untrusted follow-up"}); err != nil {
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

func TestQueueCurrentFormat(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "approved"), 0700); err != nil {
		t.Fatal(err)
	}
	r := openReceiver(t, filepath.Join(dir, "reports.db"))
	defer r.Close()
	server := httptest.NewServer(r)
	defer server.Close()
	q := newQueue(server.URL, dir)
	site, err := ufb.Client{}.Discover(t.Context(), server.URL)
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
	d := legacy.NewDraft("pending")
	if err := d.Attach("a.txt", "text/plain", "file", []byte("a")); err != nil {
		t.Fatal(err)
	}
	q := newQueue("", t.TempDir())
	s := legacy.Submission{Receipt: legacy.Receipt{ID: d.Manifest.ID}, Manifest: d.Manifest, Transfers: []legacy.Transfer{{ID: d.Manifest.Artifacts[0].ID}}}
	item, err := classifyOlder(q, s)
	if err != nil || item.Status != "uploading" || item.Message != "" {
		t.Fatal(item, err)
	}
}

func TestTitleRevisionCompatibility(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{"approved", "processed"} {
		if err := os.Mkdir(filepath.Join(dir, name), 0700); err != nil {
			t.Fatal(err)
		}
	}
	r := openReceiver(t, filepath.Join(dir, "test.db"))
	defer r.Close()
	server := httptest.NewServer(r)
	defer server.Close()
	q := newQueue(server.URL, dir)
	m := legacy.NewDraft("Synthetic").Manifest
	m.Subject = "Example"
	m.SubjectSource = "generated"
	receipt, err := q.client.Submit(t.Context(), m)
	if err != nil {
		t.Fatal(err)
	}
	s := legacy.Submission{Receipt: receipt, Manifest: m}
	// Serialize a historical record independently of the compatibility code.
	legacy := json.RawMessage(fmt.Sprintf(`{"ufb":"%s","id":"%s","message":"Synthetic","title":"Example","titleSource":"generated","artifacts":[]}`, legacy.Version, m.ID))
	hash := func(values ...any) string {
		data, err := json.Marshal(values)
		if err != nil {
			t.Fatal(err)
		}
		return fmt.Sprintf("%x", sha256.Sum256(data))
	}
	old := hash(server.URL, receipt, legacy, "unverified")
	write := func(path string, data []byte) {
		t.Helper()
		if err := os.WriteFile(path, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	id := m.ID.String()
	record, err := json.Marshal(decision{ID: id, Revision: old, Outcome: "waiting"})
	if err != nil {
		t.Fatal(err)
	}
	write(filepath.Join(dir, "processed", id+"-"+old+".json"), record)
	poll := func(confirmed string) []queueItem {
		t.Helper()
		t.Setenv("UFB_CONFIRMED_REVISION", confirmed)
		_, p, err := q.poll(t.Context(), nil, struct{}{})
		if err != nil {
			t.Fatal(err)
		}
		return p.Items
	}
	if len(poll("")) != 0 || len(poll(old)) != 0 {
		t.Fatal("reopened historical decision")
	}
	item, err := classifyOlder(q, s)
	if err != nil || item.Status != "unverified" || item.Revision == old {
		t.Fatal("legacy revision granted approval")
	}
	if items := poll(item.Revision); len(items) != 1 || items[0].Status != "approved" {
		t.Fatal("current revision cannot reopen waiting decision")
	}
	write(filepath.Join(dir, "approved", id+".dev"), []byte(hash(receipt, legacy)))
	if items := poll(""); len(items) != 0 {
		t.Fatal("development proof accepted outside trusted origin")
	}
	q.origin = "http://127.0.0.1:57704"
	if item, err := classifyOlder(q, s); err != nil || item.Status != "approved" || item.priorRevision != hash(q.origin, receipt, legacy, "approved") {
		t.Fatal("exact historical sender proof not honored")
	}
	s.Manifest.SubjectSource = ""
	if item, err := classifyOlder(q, s); err != nil || item.Status != "unverified" || item.Message != "" {
		t.Fatal("changed generation provenance inherited approval")
	}
}
