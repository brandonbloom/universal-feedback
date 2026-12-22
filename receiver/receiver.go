// Package receiver serves a site and its feedback to a single trusted local user.
package receiver

import (
	"net"
	"net/http"
	"strings"

	"github.com/brandonbloom/universal-feedback/sink"
)

// DocsOrigins are the pages of this project that may send to a local receiver.
var DocsOrigins = []string{"https://ufb.brandonbloom.name", "http://127.0.0.1:8787", "http://localhost:8787"}

// Receiver puts a static site beside a feedback handler. Use only on loopback.
type Receiver struct {
	Feedback    *sink.Handler
	Site        http.Handler // May be nil.
	localSender string
}

// ServeHTTP refuses other computers, and keeps other sites from reading this one.
// Feedback has its own rule for pages elsewhere, in its Origins.
func (r *Receiver) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	host, _, err := net.SplitHostPort(req.Host)
	if err != nil {
		host = strings.Trim(req.Host, "[]")
	}
	peer, _, peerErr := net.SplitHostPort(req.RemoteAddr)
	origins := req.Header.Values("Origin")
	sites := req.Header.Values("Sec-Fetch-Site")
	if peerErr != nil || !net.ParseIP(peer).IsLoopback() || len(origins) > 1 || len(sites) > 1 ||
		(host != "localhost" && host != "127.0.0.1" && host != "::1") {
		w.WriteHeader(403)
		return
	}
	if isFeedback(req.URL.Path) {
		r.Feedback.ServeHTTP(w, req)
		return
	}
	foreignOrigin := len(origins) != 0 && origins[0] != "http://"+req.Host
	foreignSite := len(sites) != 0 && sites[0] != "same-origin" && sites[0] != "none"
	if foreignOrigin || foreignSite {
		w.WriteHeader(403)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	connect := ""
	if req.URL.Path == "/app/" {
		connect = "connect-src 'self' https:; "
	} else if req.Host == "localhost:8787" || req.Host == "127.0.0.1:8787" {
		path := req.URL.Path
		if path == "/" || (strings.Count(path, "/") == 1 && strings.HasSuffix(path, ".html") && path != "/demo.html") {
			connect = "connect-src 'self' http://127.0.0.1:57704/feedback http://127.0.0.1:57704/up/; "
		}
	}
	w.Header().Set("Content-Security-Policy", connect+"default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; object-src 'none'")
	if r.Site == nil {
		w.WriteHeader(404)
	} else if req.Method != "GET" && req.Method != "HEAD" {
		w.WriteHeader(405)
	} else {
		r.Site.ServeHTTP(w, req)
	}
}

func isFeedback(path string) bool {
	return path == "/.well-known/ufb.json" || path == "/feedback" || path == "/reports" || strings.HasPrefix(path, "/reports/") || strings.HasPrefix(path, "/up/")
}
