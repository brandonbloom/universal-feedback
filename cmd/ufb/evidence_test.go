package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/brandonbloom/universal-feedback/receiver"
)

func TestOperatorEvidence(t *testing.T) {
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	dir := t.TempDir()
	r, err := receiver.Open(filepath.Join(dir, "db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	var corrupt atomic.Bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if corrupt.Load() && strings.Contains(req.URL.Path, "/artifacts/") {
			w.Header().Set("Content-Type", "application/octet-stream")
			w.Write([]byte("bad body"))
			return
		}
		r.ServeHTTP(w, req)
	}))
	defer server.Close()
	q := feedbackQueue{client: legacy.Client{Origin: server.URL}, dir: dir}
	ctx := context.Background()
	send := func(message string) legacy.Submission {
		d := legacy.NewDraft(message)
		for _, a := range []struct{ kind, data string }{
			{"text/plain", "Keep this\nAuthorization: Bearer fake\nuser@example.test\nOK"},
			{"application/octet-stream", "hidden"},
		} {
			if err := d.Attach("private-name", a.kind, "file", []byte(a.data)); err != nil {
				t.Fatal(err)
			}
		}
		file, err := os.CreateTemp(dir, "draft")
		if err != nil {
			t.Fatal(err)
		}
		if err := d.WriteToZIP(file); err != nil {
			t.Fatal(err)
		}
		file.Close()
		b, err := legacy.OpenBundle(file.Name())
		if err != nil {
			t.Fatal(err)
		}
		defer b.Close()
		if _, err := q.client.Submit(ctx, d.Manifest); err != nil {
			t.Fatal(err)
		}
		if err := q.client.Resume(ctx, b); err != nil {
			t.Fatal(err)
		}
		report, err := q.client.Read(ctx, d.Manifest.ID)
		if err != nil {
			t.Fatal(err)
		}
		return report
	}
	read := func(item queueItem, index int) evidenceResult {
		_, got, err := q.readEvidence(ctx, nil, evidenceInput{
			ID:       item.ID,
			Revision: item.Revision,
			Index:    index,
		})
		if err != nil {
			t.Fatal(err)
		}
		return got
	}
	report := send("safe\ntoken=hidden")
	item, err := q.classify(report)
	if err != nil {
		t.Fatal(err)
	}
	for _, i := range []int{-1, 0, 1} {
		if read(item, i).Kind != "withheld" {
			t.Fatal("unverified evidence returned")
		}
	}
	t.Setenv("UFB_CONFIRMED_REVISION", item.Revision)
	if got := read(item, 0); got.Kind != "text" || got.Text != "safe\n[redacted]" {
		t.Fatal(got)
	}
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	if err := os.Mkdir(filepath.Join(dir, "approved"), 0700); err != nil {
		t.Fatal(err)
	}
	for _, s := range []legacy.Submission{report, send("")} {
		marker := filepath.Join(dir, "approved", s.ID.String()+".sha256")
		if err := os.WriteFile(marker, []byte(fmt.Sprintf("%x", sha256.Sum256([]byte(s.Manifest.Message)))), 0600); err != nil {
			t.Fatal(err)
		}
		current, err := q.classify(s)
		if err != nil || current.Status != "needs_review" {
			t.Fatal(err)
		}
		if _, _, err := q.resolve(ctx, nil, decision{
			ID:       current.ID,
			Revision: current.Revision,
			Outcome:  "waiting",
		}); err != nil {
			t.Fatal(err)
		}
		if read(item, 1).Kind != "withheld" {
			t.Fatal("stale revision")
		}
		meta := read(current, -1)
		raw, _ := json.Marshal(meta)
		if meta.Kind != "metadata" || *meta.Count != 2 || (*meta.Items)[0].Type != "text" || (*meta.Items)[1].Type != "unsupported" || bytes.Contains(raw, []byte("private-name")) {
			t.Fatal(meta)
		}
		if got := read(current, 1); got.Text != "Keep this\n[redacted]\n[redacted]\nOK" {
			t.Fatal(got)
		}
		for _, idx := range []int{-2, 2, 3} {
			if read(current, idx).Kind != "withheld" {
				t.Fatal("invalid attachment exposed")
			}
		}
		corrupt.Store(true)
		if read(current, 1).Kind != "withheld" {
			t.Fatal("corrupt bytes exposed")
		}
		corrupt.Store(false)
		if err := os.Remove(marker); err != nil {
			t.Fatal(err)
		}
		if read(current, 1).Kind != "withheld" {
			t.Fatal("revoked marker ignored")
		}
	}
}

func TestEvidenceSanitizing(t *testing.T) {
	for _, line := range []string{"api_key:sample", "credential=unsafe", "Access-token: x", "Basic YWJjZGVm", "Bearer short", "email@domain.test"} {
		if got := scrubEvidenceText([]byte("ok\n" + line)); got.Text != "ok\n[redacted]" {
			t.Fatal(got)
		}
	}
	for _, raw := range []string{"a\x00b", "\xff", "-----BEGIN RSA PRIVATE KEY-----\nmarker\n-----END RSA PRIVATE KEY-----", strings.Repeat("a ", 10000)} {
		if scrubEvidenceText([]byte(raw)).Kind != "withheld" {
			t.Fatal("returned unsafe text")
		}
	}
	var input bytes.Buffer
	if err := png.Encode(&input, image.NewRGBA(image.Rect(0, 0, 1, 1))); err != nil {
		t.Fatal(err)
	}
	input.WriteString("private metadata")
	for _, helper := range []string{"", "relative", "/usr/bin/false"} {
		t.Setenv("UFB_EVIDENCE_HELPER", helper)
		if scrubEvidenceImage(context.Background(), "image/png", input.Bytes()).Kind != "withheld" {
			t.Fatal("image fallback")
		}
	}
	// Substitute a test process for the opt-in OCR helper.
	t.Setenv("UFB_EVIDENCE_HELPER", "/bin/cat")
	got := scrubEvidenceImage(context.Background(), "image/png", input.Bytes())
	clean, err := base64.StdEncoding.DecodeString(got.PNG)
	if err != nil || got.Kind != "image" || bytes.Contains(clean, []byte("private metadata")) {
		t.Fatal(got.Kind, err)
	}
	if scrubEvidenceImage(context.Background(), "image/jpeg", input.Bytes()).Kind != "withheld" {
		t.Fatal("type mismatch")
	}
}

func TestEvidenceUnknownCollector(t *testing.T) {
	for _, a := range []legacy.Artifact{
		{Profile: "logs", MediaType: "text/plain"},
		{Profile: "file", Source: "private", MediaType: "image/png"},
	} {
		if evidenceKind(a) != "unsupported" {
			t.Fatal("unsupported source exposed")
		}
	}
}

func TestScreenshotProfile(t *testing.T) {
	if evidenceKind(legacy.Artifact{Profile: "screenshot", MediaType: "image/png"}) != "image" {
		t.Fatal("expected screened image")
	}
	for kind, reason := range map[string]string{"video/mp4": "video", "audio/mp4": "audio", "image/heic": "unsupported image format or size"} {
		if previewReason(legacy.Artifact{Profile: "file", MediaType: kind}) != reason {
			t.Fatal("expected type-only reason")
		}
	}
}
