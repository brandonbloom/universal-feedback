package receiver

import (
	"bytes"
	"context"
	"mime/multipart"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/google/uuid"
)

func TestDocsFeedback(t *testing.T) {
	r, err := Open(filepath.Join(t.TempDir(), "inbox.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	const host = "127.0.0.1:57704"
	const origin = "https://www.brandonbloom.name"
	key := uuid.NewString()
	request := func(method, message string) *http.Request {
		t.Helper()
		var body bytes.Buffer
		form := multipart.NewWriter(&body)
		if err := form.WriteField("message", message); err != nil {
			t.Fatal(err)
		}
		if err := form.Close(); err != nil {
			t.Fatal(err)
		}
		ctx := context.WithValue(t.Context(), http.LocalAddrContextKey, &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 57704})
		var req *http.Request
		if method == "OPTIONS" {
			req = httptest.NewRequestWithContext(ctx, method, "http://"+host+"/ufb/form", nil)
			req.Header.Set("Access-Control-Request-Method", "POST")
			req.Header.Set("Access-Control-Request-Headers", "content-type, idempotency-key")
		} else {
			req = httptest.NewRequestWithContext(ctx, method, "http://"+host+"/ufb/form", &body)
			req.Header.Set("Content-Type", form.FormDataContentType())
			req.Header.Set("Idempotency-Key", key)
		}
		req.RemoteAddr = "127.0.0.1:30000"
		req.Header.Set("Origin", origin)
		req.Header.Set("Sec-Fetch-Site", "cross-site")
		return req
	}
	check := func(handler http.HandlerFunc, req *http.Request, status int, allowed string) http.Header {
		t.Helper()
		w := httptest.NewRecorder()
		handler(w, req)
		h := w.Header()
		if w.Code != status || w.Body.Len() != 0 || h.Get("Access-Control-Allow-Origin") != allowed || h.Get("Access-Control-Allow-Credentials") != "" || h.Get("Location") != "" {
			t.Fatalf("unexpected response status %d, %d bytes, headers %v", w.Code, w.Body.Len(), h)
		}
		return h
	}
	for _, method := range []string{"POST", "OPTIONS"} {
		check(r.ServeHTTP, request(method, "test"), 403, "")
	}
	for _, change := range []func(*http.Request){
		func(q *http.Request) { q.Host = "localhost:57704" },
		func(q *http.Request) { q.RemoteAddr = "192.0.2.1:5000" },
		func(q *http.Request) { *q = *q.WithContext(t.Context()) },
		func(q *http.Request) { q.Header.Set("Origin", origin+".invalid") },
		func(q *http.Request) { q.Header.Add("Origin", origin) },
		func(q *http.Request) { q.Header.Del("Origin") },
		func(q *http.Request) { q.Header.Set("Cookie", "") },
		func(q *http.Request) { q.Header.Set("Authorization", "Bearer test") },
		func(q *http.Request) { q.Header.Del("Idempotency-Key") },
		func(q *http.Request) { q.URL.Path = "/ufb/submissions" },
		func(q *http.Request) { q.Method = "GET"; q.URL.Path = "/ufb/submissions" },
		func(q *http.Request) { q.Method = "GET" },
	} {
		req := request("POST", "denied")
		change(req)
		check(r.ServeDocsFeedback, req, 403, "")
	}
	for name, value := range map[string]string{
		"Access-Control-Request-Method":          "GET",
		"Access-Control-Request-Headers":         "idempotency-key, authorization",
		"Access-Control-Request-Private-Network": "false",
		"Cookie":                                 "test=1",
	} {
		req := request("OPTIONS", "")
		req.Header.Set(name, value)
		check(r.ServeDocsFeedback, req, 403, "")
	}
	for _, site := range []string{origin, "https://ufb.brandonbloom.name", "http://127.0.0.1:8787", "http://localhost:8787"} {
		req := request("OPTIONS", "")
		req.Header.Set("Origin", site)
		private := ""
		if site == origin {
			private = "true"
			req.Header.Set("Access-Control-Request-Private-Network", private)
		}
		h := check(r.ServeDocsFeedback, req, 204, site)
		if h.Get("Access-Control-Allow-Private-Network") != private || h.Get("Access-Control-Allow-Methods") != "POST" || h.Get("Access-Control-Allow-Headers") != "Idempotency-Key, Content-Type" {
			t.Fatal(h)
		}
		req = request("POST", "synthetic")
		req.Header.Set("Origin", site)
		check(r.ServeDocsFeedback, req, 204, site)
	}
	check(r.ServeDocsFeedback, request("POST", "conflict"), 400, origin)
	req := request("POST", "synthetic")
	req.ContentLength = formLimit + 1
	check(r.ServeDocsFeedback, req, 413, origin)
}
