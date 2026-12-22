package sink

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

// Edition is the draft of the spec this package follows.
const Edition = "2026.12.22"

const (
	defaultMaxBytes    = 32 << 20
	defaultMaxUnpacked = 128 << 20
)

// Handler serves a sink: the site description, the address that takes reports,
// and the addresses that take their late files.
type Handler struct {
	Store *Store
	// Name, Audience and Privacy describe the receiver to reporters. Audience is
	// "public", "private" or empty when undecided.
	Name, Audience, Privacy string
	// Form is the JSON list of details to ask for. Empty means none.
	Form json.RawMessage
	// PublicURL is the sink's own origin, such as https://feedback.example.net.
	// Empty means the address each request was sent to.
	PublicURL string
	// AnyOrigin lets web pages on every site send reports.
	AnyOrigin bool
	// MaxBytes bounds a request, and MaxUnpacked what a bundle unpacks to and the
	// size of a late file. Zero means 32 MiB and 128 MiB.
	MaxBytes, MaxUnpacked int64
}

func (h *Handler) maxBytes() int64 {
	if h.MaxBytes > 0 {
		return h.MaxBytes
	}
	return defaultMaxBytes
}

func (h *Handler) maxUnpacked() int64 {
	if h.MaxUnpacked > 0 {
		return h.MaxUnpacked
	}
	return defaultMaxUnpacked
}

func (h *Handler) origin(req *http.Request) string {
	if h.PublicURL != "" {
		return strings.TrimSuffix(h.PublicURL, "/")
	}
	if req.TLS != nil {
		return "https://" + req.Host
	}
	return "http://" + req.Host
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", "no-store")
	secret, upload := strings.CutPrefix(req.URL.Path, "/up/")
	allow, serve := "", func() error { return nil }
	switch {
	case req.URL.Path == "/.well-known/ufb.json":
		allow, serve = "GET", func() error { return h.describe(w, req) }
	case req.URL.Path == "/feedback":
		allow, serve = "POST", func() error { return h.send(w, req) }
	case upload:
		allow, serve = "PUT", func() error { return h.upload(w, req, secret) }
	default:
		problem(w, http.StatusNotFound, "There is nothing at this address.")
		return
	}
	if h.AnyOrigin || allow == "GET" {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		if req.Method == http.MethodOptions {
			w.Header().Set("Access-Control-Allow-Methods", allow)
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
			w.WriteHeader(http.StatusNoContent)
			return
		}
	}
	if req.Method != allow && !(allow == "GET" && req.Method == http.MethodHead) {
		w.Header().Set("Allow", allow)
		problem(w, http.StatusMethodNotAllowed, "Use "+allow+" here.")
		return
	}
	if err := serve(); err != nil {
		fail(w, err)
	}
}

func (h *Handler) describe(w http.ResponseWriter, req *http.Request) error {
	site := map[string]any{
		"ufb": Edition,
		"send": map[string]any{
			"url":      h.origin(req) + "/feedback",
			"accepts":  []string{"text/markdown", "application/zip"},
			"maxBytes": h.maxBytes(),
			"later":    true,
		},
	}
	for key, value := range map[string]string{"name": h.Name, "audience": h.Audience, "privacy": h.Privacy} {
		if value != "" {
			site[key] = value
		}
	}
	if len(h.Form) > 0 {
		site["form"] = h.Form
	}
	return answer(w, site)
}

var errType = errors.New("send text/markdown or application/zip")

func (h *Handler) send(w http.ResponseWriter, req *http.Request) error {
	kind, params, err := mime.ParseMediaType(req.Header.Get("Content-Type"))
	charset := params["charset"]
	if err != nil || kind != "text/markdown" && kind != "application/zip" || charset != "" && !strings.EqualFold(charset, "utf-8") {
		return errType
	}
	body := http.MaxBytesReader(w, req.Body, h.maxBytes())
	var report *Report
	if kind == "text/markdown" {
		data, err := io.ReadAll(body)
		if err != nil {
			return readError(err)
		}
		if report, err = ParseMarkdown(data); err != nil {
			return err
		}
	} else {
		// A ZIP's index is at its end, so the bundle has to land somewhere first.
		file, err := os.CreateTemp(filepath.Join(h.Store.dir, "incoming"), "")
		if err != nil {
			return err
		}
		defer os.Remove(file.Name())
		defer file.Close()
		size, err := io.Copy(file, body)
		if err != nil {
			return readError(err)
		}
		if report, err = ParseBundle(file, size, h.maxUnpacked()); err != nil {
			return err
		}
	}
	for _, f := range report.Later {
		if f.Size > h.maxUnpacked() {
			return ErrTooLarge
		}
	}
	missing, err := h.Store.Add(report)
	if err != nil {
		return err
	}
	if len(missing) == 0 {
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	uploads := map[string]string{}
	for path, secret := range missing {
		uploads[path] = h.origin(req) + "/up/" + secret
	}
	return answer(w, map[string]any{"uploads": uploads})
}

func (h *Handler) upload(w http.ResponseWriter, req *http.Request, secret string) error {
	if err := h.Store.Upload(secret, req.Body); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func answer(w http.ResponseWriter, value any) error {
	w.Header().Set("Content-Type", "application/json")
	return json.NewEncoder(w).Encode(value)
}

var errRead = errors.New("the request ended early")

func readError(err error) error {
	var large *http.MaxBytesError
	if errors.As(err, &large) {
		return ErrTooLarge
	}
	return errors.Join(errRead, err)
}

func fail(w http.ResponseWriter, err error) {
	for _, known := range []struct {
		err  error
		code int
	}{
		{ErrInvalid, http.StatusBadRequest},
		{errRead, http.StatusBadRequest},
		{ErrNoUpload, http.StatusNotFound},
		{ErrConflict, http.StatusConflict},
		{ErrRemoved, http.StatusGone},
		{ErrTooLarge, http.StatusRequestEntityTooLarge},
		{errType, http.StatusUnsupportedMediaType},
	} {
		if errors.Is(err, known.err) {
			problem(w, known.code, err.Error())
			return
		}
	}
	// The report may be named in the error, so keep it out of the answer.
	log.Print("sink: ", err)
	problem(w, http.StatusInternalServerError, "The report couldn't be stored. Try again later.")
}

func problem(w http.ResponseWriter, code int, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(map[string]any{"title": http.StatusText(code), "status": code, "detail": detail})
}
