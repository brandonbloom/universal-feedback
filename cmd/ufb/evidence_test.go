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
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func TestOperatorEvidence(t *testing.T) {
	t.Setenv("UFB_CONFIRMED_REVISION", "")
	dir := t.TempDir()
	q := serveQueue(t, dir)
	ctx := context.Background()
	send := func(message string) string {
		d := ufb.NewDraft(message)
		d.Attach("private-name.txt", []byte("Keep this\nAuthorization: Bearer fake\nuser@example.test\nOK"))
		d.Attach("private-name.bin", []byte("hidden"))
		return submit(t, q, d)
	}
	classify := func(id string) queueItem {
		t.Helper()
		report, err := q.find(ctx, q.address(id))
		if err != nil {
			t.Fatal(err)
		}
		item, err := q.classify(report)
		if err != nil {
			t.Fatal(err)
		}
		return item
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
	const message = "safe\ntoken=hidden"
	id := send(message)
	item := classify(id)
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
	for id, message := range map[string]string{id: message, send(""): ""} {
		marker := filepath.Join(dir, "approved", id+".sha256")
		if err := os.WriteFile(marker, []byte(fmt.Sprintf("%x", sha256.Sum256([]byte(message)))), 0600); err != nil {
			t.Fatal(err)
		}
		current := classify(id)
		if current.Status != "needs_review" {
			t.Fatal(current)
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
		// Files are listed by path, so the .bin comes first.
		if meta.Kind != "metadata" || *meta.Count != 2 || (*meta.Items)[0].Type != "unsupported" || (*meta.Items)[1].Type != "text" || bytes.Contains(raw, []byte("private-name")) {
			t.Fatal(string(raw))
		}
		if got := read(current, 2); got.Text != "Keep this\n[redacted]\n[redacted]\nOK" {
			t.Fatal(got)
		}
		for _, idx := range []int{-2, 1, 3} {
			if read(current, idx).Kind != "withheld" {
				t.Fatal("invalid attachment exposed")
			}
		}
		if err := os.Remove(marker); err != nil {
			t.Fatal(err)
		}
		if read(current, 2).Kind != "withheld" {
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

func TestEvidenceTypes(t *testing.T) {
	if evidenceKind(queueFile{mediaType: "text/plain"}) != "unsupported" {
		t.Fatal("collector exposed")
	}
	if evidenceKind(queueFile{mediaType: "image/png", reviewed: true}) != "image" {
		t.Fatal("expected screened image")
	}
	for kind, reason := range map[string]string{"video/mp4": "video", "audio/mp4": "audio", "image/heic": "unsupported image format or size"} {
		if previewReason(queueFile{mediaType: kind, reviewed: true}) != reason {
			t.Fatal("expected type-only reason")
		}
	}
}
