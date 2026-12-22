package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"mime/multipart"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/google/uuid"
)

func TestLocalWebSender(t *testing.T) {
	dir := t.TempDir()
	markers := filepath.Join(dir, "approved")
	if err := os.Mkdir(markers, 0700); err != nil {
		t.Fatal(err)
	}
	r := openReceiver(t, filepath.Join(dir, "test.db"))
	defer r.Close()
	const base = "http://127.0.0.1:57704"
	q := newQueue(base, dir)
	ctx := context.WithValue(t.Context(), http.LocalAddrContextKey, &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 57704})
	send := func(id uuid.UUID, origin, mode string, studio bool) legacy.Submission {
		t.Helper()
		var body bytes.Buffer
		var req *http.Request
		if studio {
			draft := legacy.NewDraft("Local UI feedback")
			draft.Manifest.ID = id
			if err := json.NewEncoder(&body).Encode(draft.Manifest); err != nil {
				t.Fatal(err)
			}
			req = httptest.NewRequestWithContext(ctx, "POST", base+"/ufb/submissions", &body)
			req.Header.Set("Content-Type", "application/json")
		} else {
			form := multipart.NewWriter(&body)
			if err := form.WriteField("message", "Local UI feedback"); err != nil {
				t.Fatal(err)
			}
			if err := form.Close(); err != nil {
				t.Fatal(err)
			}
			req = httptest.NewRequestWithContext(ctx, "POST", base+"/ufb/form", &body)
			req.Header.Set("Content-Type", form.FormDataContentType())
			req.Header.Set("Idempotency-Key", id.String())
		}
		req.RemoteAddr = "127.0.0.1:41332"
		req.Header.Set("Origin", origin)
		req.Header.Set("Sec-Fetch-Mode", mode)
		req.Header.Set("Sec-Fetch-Dest", "empty")
		if origin == base {
			req.Header.Set("Sec-Fetch-Site", "same-origin")
		} else {
			req.Header.Set("Sec-Fetch-Site", "cross-site")
		}
		w := httptest.NewRecorder()
		r.ServeDocsFeedback(w, req)
		if origin != base && (w.Code != 204 || w.Body.Len() != 0) || origin == base && w.Code != 200 {
			t.Fatalf("delivery %d", w.Code)
		}
		read := httptest.NewRequest("GET", base+"/ufb/submissions/"+id.String(), nil)
		read.RemoteAddr = req.RemoteAddr
		w = httptest.NewRecorder()
		r.ServeHTTP(w, read)
		var s legacy.Submission
		if err := json.NewDecoder(w.Body).Decode(&s); err != nil {
			t.Fatal(err)
		}
		return s
	}
	check := func(s legacy.Submission, want string) {
		t.Helper()
		got, err := classifyOlder(q, s)
		if err != nil || got.Status != want {
			t.Fatalf("got %s, %v want %s", got.Status, err, want)
		}
	}
	const docs = "http://127.0.0.1:8787"
	old := uuid.New()
	check(send(old, docs, "cors", false), "unverified")
	if err := r.EnableLocalSender(markers); err != nil {
		t.Fatal(err)
	}
	check(send(old, docs, "cors", false), "unverified")
	hosted := uuid.New()
	check(send(hosted, "https://ufb.brandonbloom.name", "cors", false), "unverified")
	check(send(hosted, docs, "cors", false), "unverified")
	check(send(uuid.New(), docs, "navigate", false), "unverified")
	check(send(uuid.New(), "http://localhost:8787", "cors", false), "approved")
	check(send(uuid.New(), base, "cors", true), "approved")
	s := send(uuid.New(), docs, "cors", false)
	check(s, "approved")
	q.origin = "http://127.0.0.1:8787"
	check(s, "unverified")
	q.origin = base
	s.Manifest.Message = "Other text"
	check(s, "unverified")

	// The current format gets the same treatment.
	sendReport := func(id, origin, mode string) string {
		t.Helper()
		req := httptest.NewRequestWithContext(ctx, "POST", base+"/feedback", strings.NewReader("---\nid: "+id+"\n---\nLocal UI feedback"))
		req.Header.Set("Content-Type", "text/markdown")
		req.RemoteAddr = "127.0.0.1:41332"
		req.Header.Set("Origin", origin)
		req.Header.Set("Sec-Fetch-Mode", mode)
		req.Header.Set("Sec-Fetch-Dest", "empty")
		req.Header.Set("Sec-Fetch-Site", map[bool]string{true: "same-origin", false: "cross-site"}[origin == base])
		w := httptest.NewRecorder()
		r.ServeDocsFeedback(w, req)
		if w.Code != 200 || origin != base && w.Header().Get("Access-Control-Allow-Origin") != origin {
			t.Fatalf("delivery %d %v", w.Code, w.Header())
		}
		proof, err := os.ReadFile(filepath.Join(markers, id+".dev"))
		if err != nil {
			return ""
		}
		return string(proof)
	}
	first := ufb.NewID()
	if sendReport(first, "https://ufb.brandonbloom.name", "cors") != "" || sendReport(first, docs, "cors") != "" || sendReport(ufb.NewID(), docs, "navigate") != "" {
		t.Fatal("untrusted report recorded as local")
	}
	for _, origin := range []string{docs, base} {
		id := ufb.NewID()
		proof := sendReport(id, origin, "cors")
		read := httptest.NewRequest("GET", base+"/reports/"+id, nil)
		read.RemoteAddr = "127.0.0.1:41332"
		w := httptest.NewRecorder()
		r.ServeHTTP(w, read)
		var tracked ufb.Tracked
		if err := json.NewDecoder(w.Body).Decode(&tracked); err != nil {
			t.Fatal(err)
		}
		sum := sha256.Sum256([]byte("---\nid: " + id + "\n---\nLocal UI feedback"))
		if want := receiver.ReportProof(id, tracked.Received, map[string]string{"feedback.md": hex.EncodeToString(sum[:])}); proof != want {
			t.Fatal("proof doesn't match the stored report")
		}
	}
}
