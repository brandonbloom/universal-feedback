package sink

import (
	"archive/zip"
	"errors"
	"html/template"
	"io"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strconv"
	"strings"

	ufb "github.com/brandonbloom/universal-feedback"
)

const pageSize = 50

// errOutside keeps web pages and other computers out of the tracker.
var errOutside = errors.New("this tracker only answers requests from this computer")

// fromHere accepts requests that people and tools on this computer make. A page on
// another site can't pass, even if it points its own name at this address.
func fromHere(req *http.Request) bool {
	peer, _, err := net.SplitHostPort(req.RemoteAddr)
	if err != nil || !net.ParseIP(peer).IsLoopback() {
		return false
	}
	host := req.Host
	if name, _, err := net.SplitHostPort(host); err == nil {
		host = name
	}
	if ip := net.ParseIP(strings.Trim(host, "[]")); host != "localhost" && (ip == nil || !ip.IsLoopback()) {
		return false
	}
	if origin := req.Header.Get("Origin"); origin != "" && origin != "http://"+req.Host {
		return false
	}
	if req.Method == http.MethodGet && req.Header.Get("Sec-Fetch-Mode") == "navigate" && req.Header.Get("Sec-Fetch-Dest") == "document" {
		return true // Following a link shows the page to the person, not to the site.
	}
	site := req.Header.Get("Sec-Fetch-Site")
	return site == "" || site == "same-origin" || site == "none"
}

// track serves the list of reports and everything under a report's address.
func (h *Handler) track(w http.ResponseWriter, req *http.Request) {
	if !fromHere(req) {
		problem(w, http.StatusForbidden, errOutside.Error())
		return
	}
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'")
	parts := strings.Split(strings.TrimPrefix(req.URL.Path, "/reports"), "/")
	method := req.Method
	if method == http.MethodHead {
		method = http.MethodGet
	}
	routes := map[string]func() error{}
	switch {
	case req.URL.Path == "/":
		routes["GET"] = func() error { return h.listPage(w, req) }
	case len(parts) == 1:
		routes["GET"] = func() error { return h.list(w, req) }
	case len(parts) == 2:
		id := parts[1]
		routes["GET"] = func() error {
			t, err := h.tracked(req, id, true)
			if err != nil {
				return err
			}
			return answer(w, t)
		}
		routes["POST"] = func() error { return h.reply(w, req, id) }
		routes["DELETE"] = func() error {
			if err := h.Store.Remove(id); err != nil {
				return err
			}
			w.WriteHeader(http.StatusNoContent)
			return nil
		}
	case len(parts) == 3 && parts[2] == "page":
		routes["GET"] = func() error { return h.reportPage(w, req, parts[1]) }
	case len(parts) == 3 && parts[2] == "bundle":
		routes["GET"] = func() error { return h.Store.download(w, parts[1]) }
	case len(parts) == 5 && parts[2] == "messages" && parts[4] == "bundle":
		routes["GET"] = func() error {
			replies, err := h.Store.replies(parts[1])
			if err != nil {
				return err
			}
			return replies.download(w, parts[3])
		}
	case len(parts) == 4 && parts[2] == "up":
		routes["PUT"] = func() error {
			replies, err := h.Store.replies(parts[1])
			if err != nil {
				return err
			}
			return upload(w, req, replies, parts[3])
		}
	}
	serve := routes[method]
	if serve == nil && len(routes) == 0 {
		problem(w, http.StatusNotFound, "There is nothing at this address.")
	} else if serve == nil {
		allow := make([]string, 0, len(routes))
		for name := range routes {
			allow = append(allow, name)
		}
		slices.Sort(allow)
		w.Header().Set("Allow", strings.Join(allow, ", "))
		problem(w, http.StatusMethodNotAllowed, "Use "+strings.Join(allow, ", ")+" here.")
	} else if err := serve(); err != nil {
		w.Header().Del("Content-Disposition")
		fail(w, err)
	}
}

// replies opens the store of answers to a report.
func (s *Store) replies(id string) (*Store, error) {
	if _, err := s.receipt(id); err != nil {
		return nil, err
	}
	return &Store{dir: s.path(id, "replies"), mu: s.mu}, nil
}

func (h *Handler) reply(w http.ResponseWriter, req *http.Request, id string) error {
	replies, err := h.Store.replies(id)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Join(replies.dir, "incoming"), 0o700); err != nil {
		return err
	}
	stored, err := h.receive(w, req, replies)
	if err != nil {
		return err
	}
	return accepted(w, map[string]any{}, stored, h.origin(req)+"/reports/"+id+"/up/")
}

// open reads a stored report. Files that haven't arrived are in its Later.
func (s *Store) open(id string) (*receipt, *ufb.Report, error) {
	r, err := s.receipt(id)
	if err != nil {
		return nil, nil, err
	}
	data, err := os.ReadFile(s.path(id, "report", ufb.MarkdownName))
	if err != nil {
		return nil, nil, err
	}
	// Its files were checked on arrival. Reading them again here would be slow.
	report, err := ufb.ReadMarkdown(data)
	return r, report, err
}

func (h *Handler) tracked(req *http.Request, id string, messages bool) (*ufb.Tracked, error) {
	r, report, err := h.Store.open(id)
	if err != nil {
		return nil, err
	}
	stored, err := h.Store.stored(id, r)
	if err != nil {
		return nil, err
	}
	address := h.origin(req) + "/reports/" + id
	t := &ufb.Tracked{
		Report:   address,
		ID:       report.Field("id"),
		Ref:      "#" + strconv.Itoa(r.Number),
		Page:     address + "/page",
		Subject:  report.Field("subject"),
		Received: r.Received,
		Bundle:   address + "/bundle",
	}
	for path := range stored.Uploads {
		t.Missing = append(t.Missing, path)
	}
	slices.Sort(t.Missing)
	if !messages {
		return t, nil
	}
	replies, err := h.Store.replies(id)
	if err != nil {
		return nil, err
	}
	ids, err := replies.newest()
	if err != nil {
		return nil, err
	}
	slices.Reverse(ids)
	for _, reply := range ids {
		r, report, err := replies.open(reply)
		if err != nil {
			return nil, err
		}
		m := ufb.Message{ID: reply, Time: r.Received, From: "reporter", Text: report.Message}
		if len(r.Files) > 1 || len(r.Uploads) > 0 {
			m.Bundle = address + "/messages/" + reply + "/bundle"
		}
		t.Messages = append(t.Messages, m)
	}
	return t, nil
}

// newest lists the stored reports, latest first.
func (s *Store) newest() ([]string, error) {
	ids, err := s.ids()
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	numbers := map[string]int{}
	for _, id := range ids {
		r, err := s.receipt(id)
		if errors.Is(err, ErrRemoved) {
			continue
		} else if err != nil {
			return nil, err
		}
		numbers[id] = r.Number
	}
	ids = slices.DeleteFunc(ids, func(id string) bool { return numbers[id] == 0 })
	slices.SortFunc(ids, func(a, b string) int { return numbers[b] - numbers[a] })
	return ids, nil
}

// page returns one page of reports, starting after the report named by after.
func (h *Handler) page(req *http.Request) (reports []*ufb.Tracked, next string, err error) {
	ids, err := h.Store.newest()
	if err != nil {
		return nil, "", err
	}
	if after := req.URL.Query().Get("after"); after != "" {
		i := slices.Index(ids, after)
		if i < 0 {
			return nil, "", ErrNoReport
		}
		ids = ids[i+1:]
	}
	if len(ids) > pageSize {
		ids = ids[:pageSize]
		next = "?after=" + url.QueryEscape(ids[pageSize-1])
	}
	reports = []*ufb.Tracked{}
	for _, id := range ids {
		t, err := h.tracked(req, id, false)
		if errors.Is(err, ErrRemoved) {
			continue
		} else if err != nil {
			return nil, "", err
		}
		reports = append(reports, t)
	}
	return reports, next, nil
}

func (h *Handler) list(w http.ResponseWriter, req *http.Request) error {
	reports, next, err := h.page(req)
	if err != nil {
		return err
	}
	result := map[string]any{"reports": reports}
	if next != "" {
		result["next"] = h.origin(req) + "/reports" + next
	}
	return answer(w, result)
}

// download sends a stored report as a bundle, with any files that came later.
func (s *Store) download(w http.ResponseWriter, id string) error {
	if _, err := s.receipt(id); err != nil {
		return err
	}
	root := s.path(id, "report")
	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": id + ".ufb"}))
	archive := zip.NewWriter(w)
	add := func(name string) error {
		f, err := os.Open(filepath.Join(root, filepath.FromSlash(name)))
		if err != nil {
			return err
		}
		defer f.Close()
		entry, err := archive.CreateHeader(&zip.FileHeader{Name: name, Method: zip.Store})
		if err == nil {
			_, err = io.Copy(entry, f)
		}
		return err
	}
	err := add(ufb.MarkdownName)
	if err == nil {
		err = fs.WalkDir(os.DirFS(root), ".", func(name string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() || name == ufb.MarkdownName {
				return err
			}
			return add(name)
		})
	}
	if err != nil {
		// The download has started, so cut it short to show that it failed.
		panic(http.ErrAbortHandler)
	}
	return archive.Close()
}

var pages = template.Must(template.New("").Parse(`<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>{{.Title}}</title>
<style>:root{color-scheme:light dark}body{font:16px/1.5 system-ui;max-width:42rem;margin:2rem auto;padding:0 1rem}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font:inherit}small{opacity:.7}</style>
<h1>{{.Title}}</h1>
{{range .Reports}}<p><a href="{{.Page}}">{{.Ref}} {{or .Subject "No subject"}}</a><br><small>{{.Received.Format "2006-01-02 15:04 MST"}}</small></p>
{{else}}{{if not .Report}}<p>No reports yet.</p>{{end}}{{end}}
{{if .Next}}<p><a href="{{.Next}}">Older reports</a></p>{{end}}
{{with .Report}}<p><small>Received {{.Received.Format "2006-01-02 15:04 MST"}}</small></p><pre>{{$.Text}}</pre>
{{range $.Files}}<p>{{.}}</p>{{end}}{{range .Missing}}<p>{{.}} <small>hasn't arrived yet</small></p>{{end}}
<p><a href="{{.Bundle}}">Download the report</a></p>
{{range .Messages}}<hr><p><small>{{.Time.Format "2006-01-02 15:04 MST"}}</small></p><pre>{{.Text}}</pre>
{{with .Bundle}}<p><a href="{{.}}">Download with its files</a></p>{{end}}{{end}}
<p><a href="/">All reports</a></p>{{end}}`))

type pageData struct {
	Title   string
	Reports []*ufb.Tracked
	Next    string
	Report  *ufb.Tracked
	Text    string
	Files   []string
}

func show(w http.ResponseWriter, data pageData) error {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	return pages.Execute(w, data)
}

func (h *Handler) listPage(w http.ResponseWriter, req *http.Request) error {
	reports, next, err := h.page(req)
	if err != nil {
		return err
	}
	return show(w, pageData{Title: "Feedback", Reports: reports, Next: next})
}

func (h *Handler) reportPage(w http.ResponseWriter, req *http.Request, id string) error {
	t, err := h.tracked(req, id, true)
	if err != nil {
		return err
	}
	_, report, err := h.Store.open(id)
	if err != nil {
		return err
	}
	data := pageData{Title: t.Ref + " " + t.Subject, Report: t, Text: report.Message}
	root := os.DirFS(h.Store.path(id, "report"))
	err = fs.WalkDir(root, ".", func(name string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() && name != ufb.MarkdownName {
			data.Files = append(data.Files, path.Clean(name))
		}
		return err
	})
	if err != nil {
		return err
	}
	return show(w, data)
}
