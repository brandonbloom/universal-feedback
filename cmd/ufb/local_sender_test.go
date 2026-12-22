package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/brandonbloom/universal-feedback/sink"
)

func TestLocalWebSender(t *testing.T) {
	dir := t.TempDir()
	markers := filepath.Join(dir, "approved")
	if err := os.Mkdir(markers, 0700); err != nil {
		t.Fatal(err)
	}
	store, err := sink.OpenStore(filepath.Join(dir, "feedback"))
	if err != nil {
		t.Fatal(err)
	}
	r := &receiver.Receiver{Feedback: &sink.Handler{Store: store, Tracker: true, Origins: receiver.DocsOrigins}}
	const base = "http://127.0.0.1:57704"
	const docs = "http://127.0.0.1:8787"
	ctx := context.WithValue(t.Context(), http.LocalAddrContextKey, &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 57704})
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
		r.ServeHTTP(w, req)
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
	if sendReport(first, docs, "cors") != "" {
		t.Fatal("recorded before it was enabled")
	}
	if err := r.EnableLocalSender(markers); err != nil {
		t.Fatal(err)
	}
	if sendReport(first, docs, "cors") != "" {
		t.Fatal("recorded a repeat of an earlier report")
	}
	first = ufb.NewID()
	if sendReport(first, "https://ufb.brandonbloom.name", "cors") != "" || sendReport(first, docs, "cors") != "" || sendReport(ufb.NewID(), docs, "navigate") != "" {
		t.Fatal("untrusted report recorded as local")
	}
	for _, origin := range []string{docs, "http://localhost:8787", base} {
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
