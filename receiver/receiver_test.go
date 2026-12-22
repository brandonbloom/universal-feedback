package receiver

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/brandonbloom/universal-feedback/sink"
)

func openTest(t *testing.T) *Receiver {
	t.Helper()
	store, err := sink.OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return &Receiver{
		Feedback: &sink.Handler{Store: store, Tracker: true, Origins: DocsOrigins},
		Site:     http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("page")) }),
	}
}

func TestAccessBoundary(t *testing.T) {
	r := openTest(t)
	for _, tc := range []struct {
		peer, host, origin, site string
		page, feedback, read     int
	}{
		{"[::1]:1", "[::1]:80", "", "none", 200, 200, 200},
		{"127.0.0.1:1", "localhost", "http://localhost", "same-origin", 200, 200, 200},
		{"192.0.2.1:1", "localhost", "", "", 403, 403, 403},
		{"127.0.0.1:1", "example.invalid", "", "", 403, 403, 403},
		{"127.0.0.1:1", "localhost", "null", "", 403, 200, 403},
		{"127.0.0.1:1", "localhost", "http://localhost:1234", "", 403, 200, 403},
		{"127.0.0.1:1", "localhost", "", "same-site", 403, 200, 403},
		{"127.0.0.1:1", "localhost", "", "cross-site", 403, 200, 403},
	} {
		// Any page may read the site description, but not the reports.
		for path, want := range map[string]int{"/": tc.page, "/.well-known/ufb.json": tc.feedback, "/reports": tc.read} {
			req := httptest.NewRequest("GET", path, nil)
			req.RemoteAddr = tc.peer
			req.Host = tc.host
			if tc.origin != "" {
				req.Header.Set("Origin", tc.origin)
			}
			if tc.site != "" {
				req.Header.Set("Sec-Fetch-Site", tc.site)
			}
			w := httptest.NewRecorder()
			r.ServeHTTP(w, req)
			if w.Code != want {
				t.Error(tc, path, w.Code)
			}
		}
	}
}

func TestPagePolicy(t *testing.T) {
	r := openTest(t)
	for _, host := range []string{"localhost:8787", "127.0.0.1:8787", "127.0.0.1:57704"} {
		for _, path := range []string{"/", "/builder.html", "/demo.html", "/app/", "/api/go.html"} {
			req := httptest.NewRequest("GET", "http://"+host+path, nil)
			req.RemoteAddr = "127.0.0.1:1234"
			w := httptest.NewRecorder()
			r.ServeHTTP(w, req)
			policy := w.Header().Get("Content-Security-Policy")
			want := host != "127.0.0.1:57704" && (path == "/" || path == "/builder.html")
			if strings.Contains(policy, "http://127.0.0.1:57704/feedback http://127.0.0.1:57704/up/;") != want {
				t.Errorf("%s%s unexpected policy: %s", host, path, policy)
			}
			if !strings.Contains(policy, "media-src 'self' blob:;") {
				t.Errorf("%s missing local media policy: %s", path, policy)
			}
		}
	}
}

func TestDocsOrigins(t *testing.T) {
	r := openTest(t)
	send := func(method, origin string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, "http://127.0.0.1:57704/feedback", strings.NewReader("Synthetic"))
		req.RemoteAddr = "127.0.0.1:30000"
		req.Header.Set("Content-Type", "text/markdown")
		req.Header.Set("Origin", origin)
		req.Header.Set("Sec-Fetch-Site", "cross-site")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}
	for _, origin := range DocsOrigins {
		for method, status := range map[string]int{"OPTIONS": 204, "POST": 200} {
			w := send(method, origin)
			if w.Code != status || w.Header().Get("Access-Control-Allow-Origin") != origin || w.Header().Get("Access-Control-Allow-Credentials") != "" {
				t.Fatal(method, origin, w.Code, w.Header())
			}
		}
	}
	if w := send("OPTIONS", DocsOrigins[0]+".invalid"); w.Header().Get("Access-Control-Allow-Origin") != "" {
		t.Fatal("allowed another site", w.Header())
	}
}
