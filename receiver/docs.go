package receiver

import (
	"net"
	"net/http"
	"slices"
	"strings"
)

// ServeDocsFeedback adds write-only docs dogfooding on 127.0.0.1:57704.
func (r *Receiver) ServeDocsFeedback(w http.ResponseWriter, req *http.Request) {
	r.serveHTTP(w, req, true)
}

// DocsOrigins are the pages that ServeDocsFeedback takes reports from.
var DocsOrigins = []string{"https://www.brandonbloom.name", "http://127.0.0.1:8787", "http://localhost:8787"}

func allowDocs(req *http.Request) bool {
	const host = "127.0.0.1:57704"
	local, ok := req.Context().Value(http.LocalAddrContextKey).(*net.TCPAddr)
	if !ok || local.String() != host || req.Host != host || req.URL.RequestURI() != "/ufb/form" {
		return false
	}
	if !slices.Contains(DocsOrigins, req.Header.Get("Origin")) {
		return false
	}
	h := req.Header
	if len(h.Values("Cookie")) != 0 || len(h.Values("Authorization")) != 0 {
		return false
	}
	switch req.Method {
	case "POST":
		return len(h.Values("Idempotency-Key")) == 1 && h.Get("Idempotency-Key") != ""
	case "OPTIONS":
		if len(h.Values("Access-Control-Request-Method")) != 1 || h.Get("Access-Control-Request-Method") != "POST" {
			return false
		}
		private := h.Values("Access-Control-Request-Private-Network")
		if len(private) > 0 && (len(private) != 1 || private[0] != "true") {
			return false
		}
		key := false
		for _, line := range h.Values("Access-Control-Request-Headers") {
			for _, name := range strings.Split(line, ",") {
				switch strings.ToLower(strings.TrimSpace(name)) {
				case "idempotency-key":
					key = true
				case "content-type":
				default:
					return false
				}
			}
		}
		return key
	default:
		return false
	}
}

func (r *Receiver) docsForm(w http.ResponseWriter, req *http.Request) {
	h := w.Header()
	h.Set("Cache-Control", "no-store")
	if !allowDocs(req) {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	h.Set("Access-Control-Allow-Origin", req.Header.Get("Origin"))
	if req.Method == "OPTIONS" {
		h.Set("Access-Control-Allow-Methods", "POST")
		h.Set("Access-Control-Allow-Headers", "Idempotency-Key, Content-Type")
		if req.Header.Get("Access-Control-Request-Private-Network") == "true" {
			h.Set("Access-Control-Allow-Private-Network", "true")
		}
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if req.ContentLength < 0 || req.ContentLength > formLimit {
		w.WriteHeader(http.StatusRequestEntityTooLarge)
		return
	}
	req.Body = http.MaxBytesReader(w, req.Body, formLimit)
	result := &formResult{header: make(http.Header)}
	r.form(result, req)
	switch {
	case result.status == http.StatusOK:
		w.WriteHeader(http.StatusNoContent)
	case result.status >= 400 && result.status < 500:
		w.WriteHeader(http.StatusBadRequest)
	default:
		w.WriteHeader(http.StatusInternalServerError)
	}
}

// Keep receipt headers, bytes and detailed conflict statuses local.
type formResult struct {
	header http.Header
	status int
}

func (r *formResult) Header() http.Header { return r.header }

func (r *formResult) WriteHeader(status int) { r.status = status }

func (r *formResult) Write(p []byte) (int, error) {
	if r.status == 0 {
		r.status = http.StatusOK
	}
	return len(p), nil
}
