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
	"slices"
	"strconv"
	"strings"

	ufb "github.com/brandonbloom/universal-feedback"
)

const (
	defaultMaxBytes    = 32 << 20
	defaultMaxUnpacked = 128 << 20
)

// Handler serves a sink: the site description, the address that takes reports,
// and the addresses that take their late files.
type Handler struct {
	Store *Store
	// Name, Visibility and Privacy describe the receiver to reporters. Visibility is
	// "public", "private" or empty when undecided.
	Name, Visibility, Privacy string
	// Form is the JSON list of details to ask for. Empty means none.
	Form json.RawMessage
	// PublicURL is the sink's own origin, such as https://feedback.example.net.
	// Empty means the address each request was sent to.
	PublicURL string
	// Tracker lets reporters follow, answer and remove reports. It treats whoever
	// can reach it as the reporter of everything, so it only answers requests from
	// this computer.
	Tracker bool
	// AnyOrigin lets web pages on every site send reports. Origins lists sites to
	// allow instead, such as https://example.org.
	AnyOrigin bool
	Origins   []string
	// Added, if set, is called after a new report is stored.
	Added func(*http.Request, *Stored)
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
	secret, late := strings.CutPrefix(req.URL.Path, "/up/")
	allow, serve := "", func() error { return nil }
	switch {
	case req.URL.Path == "/.well-known/ufb.json":
		allow, serve = "GET", func() error { return h.describe(w, req) }
	case req.URL.Path == "/feedback":
		allow, serve = "POST", func() error { return h.send(w, req) }
	case h.Tracker && (req.URL.Path == "/" || req.URL.Path == "/reports" || strings.HasPrefix(req.URL.Path, "/reports/")):
		h.track(w, req)
		return
	case late:
		allow, serve = "PUT", func() error { return upload(w, req, h.Store, secret) }
	default:
		problem(w, http.StatusNotFound, "There is nothing at this address.")
		return
	}
	origin := ""
	if h.AnyOrigin || allow == "GET" {
		origin = "*"
	} else if from := req.Header.Get("Origin"); slices.Contains(h.Origins, from) {
		origin = from
		w.Header().Set("Vary", "Origin")
	}
	if origin != "" {
		w.Header().Set("Access-Control-Allow-Origin", origin)
		if req.Method == http.MethodOptions {
			w.Header().Set("Access-Control-Allow-Methods", allow)
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
			if req.Header.Get("Access-Control-Request-Private-Network") == "true" {
				w.Header().Set("Access-Control-Allow-Private-Network", "true")
			}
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
		"ufb": ufb.Edition,
		"send": map[string]any{
			"url":      h.origin(req) + "/feedback",
			"accepts":  []string{"text/markdown", "application/zip"},
			"maxBytes": h.maxBytes(),
			"later":    true,
		},
	}
	for key, value := range map[string]string{"name": h.Name, "visibility": h.Visibility, "privacy": h.Privacy} {
		if value != "" {
			site[key] = value
		}
	}
	if len(h.Form) > 0 {
		site["form"] = h.Form
	}
	if h.Tracker {
		site["tracker"] = map[string]any{"page": h.origin(req) + "/", "reports": h.origin(req) + "/reports"}
	}
	return answer(w, site)
}

var errType = errors.New("send text/markdown or application/zip")

func (h *Handler) send(w http.ResponseWriter, req *http.Request) error {
	stored, err := h.receive(w, req, h.Store)
	if err != nil {
		return err
	}
	if stored.New && h.Added != nil {
		h.Added(req, stored)
	}
	result := map[string]any{}
	if h.Tracker {
		result["ref"] = "#" + strconv.Itoa(stored.Number)
		result["report"] = h.origin(req) + "/reports/" + stored.ID
		result["page"] = h.origin(req) + "/reports/" + stored.ID + "/page"
	}
	return accepted(w, result, stored, h.origin(req)+"/up/")
}

// accepted confirms a stored report, with an address for each missing file.
func accepted(w http.ResponseWriter, result map[string]any, stored *Stored, prefix string) error {
	if len(stored.Uploads) > 0 {
		uploads := map[string]string{}
		for path, secret := range stored.Uploads {
			uploads[path] = prefix + secret
		}
		result["uploads"] = uploads
	}
	if len(result) == 0 {
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	return answer(w, result)
}

// receive reads a report from a request and stores it.
func (h *Handler) receive(w http.ResponseWriter, req *http.Request, store *Store) (*Stored, error) {
	kind, params, err := mime.ParseMediaType(req.Header.Get("Content-Type"))
	charset := params["charset"]
	if err != nil || kind != "text/markdown" && kind != "application/zip" || charset != "" && !strings.EqualFold(charset, "utf-8") {
		return nil, errType
	}
	body := http.MaxBytesReader(w, req.Body, h.maxBytes())
	var report *ufb.Report
	if kind == "text/markdown" {
		data, err := io.ReadAll(body)
		if err != nil {
			return nil, readError(err)
		}
		if report, err = ufb.ParseMarkdown(data); err != nil {
			return nil, err
		}
	} else {
		// A ZIP's index is at its end, so the bundle has to land somewhere first.
		file, err := os.CreateTemp(filepath.Join(h.Store.dir, "incoming"), "")
		if err != nil {
			return nil, err
		}
		defer os.Remove(file.Name())
		defer file.Close()
		size, err := io.Copy(file, body)
		if err != nil {
			return nil, readError(err)
		}
		if report, err = ufb.ParseBundle(file, size, h.maxUnpacked()); err != nil {
			return nil, err
		}
	}
	for _, f := range report.Later {
		if f.Size > h.maxUnpacked() {
			return nil, ufb.ErrTooLarge
		}
	}
	return store.Add(report)
}

func upload(w http.ResponseWriter, req *http.Request, store *Store, secret string) error {
	if err := store.Upload(secret, req.Body); err != nil {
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
		return ufb.ErrTooLarge
	}
	return errors.Join(errRead, err)
}

func fail(w http.ResponseWriter, err error) {
	for _, known := range []struct {
		err  error
		code int
	}{
		{ufb.ErrInvalid, http.StatusBadRequest},
		{errRead, http.StatusBadRequest},
		{ErrNoUpload, http.StatusNotFound},
		{ErrNoReport, http.StatusNotFound},
		{ErrConflict, http.StatusConflict},
		{ErrRemoved, http.StatusGone},
		{ufb.ErrTooLarge, http.StatusRequestEntityTooLarge},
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
