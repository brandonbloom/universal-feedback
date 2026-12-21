package ufb

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"sync/atomic"
	"testing"
)

func testSubmission(t *testing.T) (*Bundle, Submission) {
	t.Helper()
	d := NewDraft("demo")
	s := Submission{Receipt: Receipt{
		ID:       d.Manifest.ID,
		Received: "2026-12-21T00:00:00+00:00",
	}}
	for _, n := range []int{ChunkSize + 3, 4} {
		if err := d.Attach("part", "application/octet-stream", "file", bytes.Repeat([]byte("x"), n)); err != nil {
			t.Fatal(err)
		}
	}
	s.Manifest = d.Manifest
	for _, a := range s.Manifest.Artifacts {
		s.Transfers = append(s.Transfers, Transfer{ID: a.ID})
	}
	return openTestBundle(t, d, false), s
}

func TestRetryProgress(t *testing.T) {
	b, s := testSubmission(t)
	s.Transfers[0].Offset = 1
	s.Transfers[1].Offset = 4
	s.Transfers[1].Complete = true
	slices.Reverse(s.Transfers)
	var puts atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		enc := json.NewEncoder(w)
		if r.Method == "GET" {
			enc.Encode(s)
			return
		}
		tr := &s.Transfers[1]
		a := s.Manifest.Artifacts[0]
		data, err := io.ReadAll(r.Body)
		if err != nil || r.URL.Query().Get("offset") != strconv.FormatInt(tr.Offset, 10) || len(data) != int(min(ChunkSize, a.Size-tr.Offset)) {
			t.Error("wrong resumed range", err)
		}
		tr.Offset += int64(len(data))
		tr.Complete = tr.Offset == a.Size
		if puts.Add(1) == 1 {
			w.WriteHeader(http.StatusConflict)
			return
		}
		enc.Encode(tr)
	}))
	defer server.Close()
	c := Client{Origin: server.URL}
	var got []int64
	notify := func(p Progress) {
		if p.Total != ChunkSize+7 {
			t.Error(p)
		}
		got = append(got, p.Confirmed)
	}
	if err := c.ResumeWithProgress(t.Context(), b, notify); !errors.Is(err, StatusError(409)) {
		t.Fatal(err)
	}
	if err := c.ResumeWithProgress(t.Context(), b, notify); err != nil {
		t.Fatal(err)
	}
	if err := c.Resume(t.Context(), b); err != nil {
		t.Fatal(err)
	}
	if puts.Load() != 2 || !slices.Equal(got, []int64{5, ChunkSize + 5, ChunkSize + 7}) {
		t.Fatal(got)
	}
}

func TestRetryRejectsStateBeforeUpload(t *testing.T) {
	for _, change := range []func(*Submission){
		func(s *Submission) { s.Manifest.Message = "different" },
		func(s *Submission) { s.Manifest.Artifacts[1].Name = "changed" },
		func(s *Submission) { s.Transfers[1] = s.Transfers[0] },
		func(s *Submission) { s.Transfers[1].Complete = true },
		func(s *Submission) { s.Transfers[1].Offset = 4 },
		func(s *Submission) { s.Transfers[1].Offset = -1 },
		func(s *Submission) { s.Transfers = s.Transfers[:1] },
		func(s *Submission) { s.Received = "invalid" },
	} {
		b, s := testSubmission(t)
		change(&s)
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != "GET" {
				t.Error("sent unverified evidence")
			}
			json.NewEncoder(w).Encode(s)
		}))
		c := Client{Origin: server.URL}
		if err := c.ResumeWithProgress(t.Context(), b, func(Progress) { t.Error("reported invalid progress") }); err == nil {
			t.Error("accepted inconsistent state")
		}
		server.Close()
	}
}

func TestReceiverReviewAndBadAck(t *testing.T) {
	b, s := testSubmission(t)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/ufb/submissions/" + s.ID.String() + "/privacy":
			io.WriteString(w, `[{"location":"manifest","status":"screened","flags":[]},{"location":"attachment","index":1,"status":"pending","flags":[]}]`)
		case "/ufb/submissions/" + s.ID.String():
			json.NewEncoder(w).Encode(s)
		default:
			json.NewEncoder(w).Encode(map[string]any{
				"id":     s.Transfers[0].ID,
				"offset": ChunkSize,
			})
		}
	}))
	defer server.Close()
	c := Client{Origin: server.URL}
	if checks, err := c.Privacy(t.Context(), s.ID); err != nil || len(checks) != 2 || checks[1].Status != "pending" {
		t.Fatal(checks, err)
	}
	count := 0
	if err := c.ResumeWithProgress(t.Context(), b, func(Progress) { count++ }); err == nil || count != 1 {
		t.Fatal("accepted missing completion flag")
	}
}
