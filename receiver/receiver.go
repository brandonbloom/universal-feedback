// Package receiver implements the UFB HTTP draft for a single trusted local user.
package receiver

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/brandonbloom/universal-feedback/sink"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// Receiver owns a transactional local database. Use only on loopback.
type Receiver struct {
	// Feedback takes reports in the current format, beside the older inbox.
	Feedback    *sink.Handler
	db          *bolt.DB
	mux         *http.ServeMux
	downloads   chan struct{}
	localSender string
}

type record struct {
	legacy.Submission
	Review   legacy.Screening
	Files    map[uuid.UUID]fileReview
	ErasedAt string
}

var metadata = []byte("report")

// Open opens or creates an inbox. Site may be nil for API-only operation.
func Open(path string, site http.Handler) (*Receiver, error) {
	db, err := bolt.Open(path, 0600, &bolt.Options{Timeout: time.Second})
	if err != nil {
		return nil, err
	}
	r := &Receiver{
		db:        db,
		mux:       http.NewServeMux(),
		downloads: make(chan struct{}, 2),
	}
	if err := db.Update(initializeHistory); err != nil {
		return nil, errors.Join(err, r.Close())
	}
	r.mux.HandleFunc("GET /.well-known/ufb.json", func(w http.ResponseWriter, req *http.Request) {
		respond(w, map[string]any{
			"$schema": "https://brandonbloom.github.io/universal-feedback/spec/" + legacy.Version + "/destination.schema.json",
			"delivery": []map[string]any{
				{"method": "resumable", "url": "/ufb", "auth": "none", "accepts": []string{"text", "files"}},
				{"method": "form", "url": "/ufb/form", "auth": "none", "accepts": []string{"text", "files"}, "maxBodyBytes": formLimit},
			},
			"tracker": map[string]string{"url": "/ufb/submissions", "auth": "none"},
		})
	})
	r.mux.HandleFunc("GET /ufb", func(w http.ResponseWriter, req *http.Request) {
		respond(w, legacy.Capabilities{
			Version:    legacy.Version,
			MaxBytes:   legacy.MaxBytes,
			ChunkBytes: legacy.ChunkSize,
			Features:   []string{"form-upload", "history", "offset-upload", "notes", "excision", "privacy-review"},
		})
	})
	r.mux.HandleFunc("GET /ufb/submissions", r.history)
	r.mux.HandleFunc("POST /ufb/submissions", r.accept)
	r.mux.HandleFunc("POST /ufb/form", r.form)
	r.mux.HandleFunc("GET /ufb/submissions/{id}", r.report)
	r.mux.HandleFunc("GET /ufb/submissions/{id}/privacy", r.privacy)
	r.mux.HandleFunc("DELETE /ufb/submissions/{id}", r.report)
	r.mux.HandleFunc("POST /ufb/submissions/{id}/notes", r.report)
	r.mux.HandleFunc("GET /ufb/submissions/{id}/artifacts/{part}", r.report)
	r.mux.HandleFunc("PUT /ufb/submissions/{id}/artifacts/{part}", r.report)
	if site != nil {
		r.mux.Handle("GET /", site)
	}
	return r, nil
}

// Close closes the inbox after the server stops.
func (r *Receiver) Close() error {
	if r.db == nil {
		return nil
	}
	err := r.db.Close()
	r.db = nil
	return err
}

// ServeHTTP restricts cross-origin reads to the public discovery document.
func (r *Receiver) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	r.serveHTTP(w, req, false)
}

func (r *Receiver) serveHTTP(w http.ResponseWriter, req *http.Request, docs bool) {
	host, _, err := net.SplitHostPort(req.Host)
	if err != nil {
		host = req.Host
		if host == "[::1]" {
			host = "::1"
		}
	}
	peer, _, peerErr := net.SplitHostPort(req.RemoteAddr)
	origins := req.Header.Values("Origin")
	sites := req.Header.Values("Sec-Fetch-Site")
	if peerErr != nil || !net.ParseIP(peer).IsLoopback() || len(origins) > 1 || len(sites) > 1 {
		w.WriteHeader(403)
		return
	}
	localHost := host == "localhost" || host == "127.0.0.1" || host == "::1"
	foreignOrigin := len(origins) != 0 && origins[0] != "http://"+req.Host
	foreignSite := len(sites) != 0 && sites[0] != "same-origin" && sites[0] != "none"
	discovery := req.Method == "GET" && req.URL.Path == "/.well-known/ufb.json"
	if docs && foreignOrigin && req.URL.Path == "/ufb/form" {
		r.docsForm(w, req)
		return
	}
	if localHost && r.Feedback != nil && isFeedback(req.URL.Path) {
		r.Feedback.ServeHTTP(w, req)
		return
	}
	if !localHost || (!discovery && (foreignOrigin || foreignSite)) {
		w.WriteHeader(403)
		return
	}
	if discovery && r.Feedback != nil {
		r.Feedback.ServeHTTP(w, req)
		return
	}
	if discovery {
		w.Header().Set("Access-Control-Allow-Origin", "*")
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
	if req.Method == "DELETE" && req.ContentLength != 0 {
		w.WriteHeader(413)
		return
	}
	if req.Method == "POST" || req.Method == "PUT" {
		limit := int64(legacy.MaxManifest)
		if req.Method == "PUT" {
			limit = legacy.ChunkSize
		} else if req.URL.Path == "/ufb/form" {
			limit = formLimit
		}
		if req.ContentLength < 0 || req.ContentLength > limit {
			w.WriteHeader(413)
			return
		}
		req.Body = http.MaxBytesReader(w, req.Body, limit)
	}
	r.mux.ServeHTTP(w, req)
}

func isFeedback(path string) bool {
	return path == "/feedback" || path == "/reports" || strings.HasPrefix(path, "/reports/") || strings.HasPrefix(path, "/up/")
}

func respond(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(v)
}

func save(b *bolt.Bucket, v record) error {
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return b.Put(metadata, data)
}

func load(b *bolt.Bucket) (record, error) {
	var v record
	if b == nil {
		return v, errors.New("missing report")
	}
	err := json.Unmarshal(b.Get(metadata), &v)
	if err == nil && (v.ID == uuid.Nil || v.Received == "" || (v.ErasedAt == "" && !validProgress(&v))) {
		err = errors.New("invalid stored report")
	}
	return v, err
}

func (r *Receiver) accept(w http.ResponseWriter, req *http.Request) {
	raw, err := io.ReadAll(req.Body)
	if err != nil {
		w.WriteHeader(413)
		return
	}
	m, err := legacy.ParseManifest(raw)
	if err != nil {
		w.WriteHeader(422)
		return
	}
	r.store(w, req, m, nil)
}

// Store a declaration or a complete form in one transaction.
func (r *Receiver) store(w http.ResponseWriter, req *http.Request, m legacy.Manifest, parts map[uuid.UUID][]byte) {
	var receipt legacy.Receipt
	created := false
	status := 200
	err := r.db.Update(func(tx *bolt.Tx) error {
		if b := tx.Bucket(m.ID[:]); b != nil {
			v, err := load(b)
			if err != nil {
				return err
			}
			receipt = v.Receipt
			if v.ErasedAt != "" {
				status = 410
			} else {
				old, _ := json.Marshal(v.Manifest)
				next, _ := json.Marshal(m)
				if !bytes.Equal(old, next) || (parts != nil && slices.ContainsFunc(v.Transfers, func(t legacy.Transfer) bool { return !t.Complete })) {
					status = 409
				}
			}
			return nil
		}
		created = true
		receipt = legacy.Receipt{ID: m.ID, Received: time.Now().UTC().Format("2006-01-02T15:04:05.000000000Z")}
		v := record{Submission: legacy.Submission{
			Receipt:   receipt,
			Manifest:  m,
			Notes:     []legacy.Note{},
			Transfers: []legacy.Transfer{},
		}}
		h := tx.Bucket(historyBucket)
		if h.Sequence()+v.reservation() > inboxBudget {
			status = 507
			return nil
		}
		b, err := tx.CreateBucket(m.ID[:])
		if err != nil {
			return err
		}
		if err := v.index(h); err != nil {
			return err
		}
		normalized, err := json.Marshal(m)
		if err != nil {
			return err
		}
		v.Review.ScanText(normalized)
		for _, a := range m.Artifacts {
			t := legacy.Transfer{ID: a.ID}
			if parts != nil {
				data := parts[a.ID]
				if err := appendChunk(b, a.ID, 0, data); err != nil {
					return err
				}
				t.Offset, t.Complete = a.Size, true
				v.screen(a, data)
			}
			v.Transfers = append(v.Transfers, t)
		}
		return save(b, v)
	})
	if err != nil {
		w.WriteHeader(500)
	} else if status != 200 {
		w.WriteHeader(status)
	} else {
		if created && r.localSender != "" && localBrowser(req) {
			r.recordLocalSender(receipt, m)
		}
		respond(w, receipt)
	}
}

func (r *Receiver) history(w http.ResponseWriter, req *http.Request) {
	limit := 50
	if req.URL.Query().Has("limit") {
		n, err := strconv.Atoi(req.URL.Query().Get("limit"))
		if err != nil || n < 1 || n > 100 {
			w.WriteHeader(422)
			return
		}
		limit = n
	}
	reports := []legacy.Submission{}
	err := r.db.View(func(tx *bolt.Tx) error {
		c := tx.Bucket(historyBucket).Cursor()
		for k, id := c.Last(); k != nil && len(reports) < limit; k, id = c.Prev() {
			v, err := load(tx.Bucket(id))
			if err != nil {
				return err
			}
			if v.ErasedAt != "" || !bytes.Equal(k, v.historyKey()) {
				return errors.New("stale history")
			}
			reports = append(reports, v.Submission)
		}
		return nil
	})
	if err != nil {
		w.WriteHeader(500)
		return
	}
	respond(w, reports)
}

func (r *Receiver) report(w http.ResponseWriter, req *http.Request) {
	id, err := uuid.Parse(req.PathValue("id"))
	if err != nil {
		w.WriteHeader(422)
		return
	}
	var raw []byte
	// Hold the slot through the response write, outside any read transaction.
	if req.PathValue("part") != "" && req.Method != "PUT" {
		select {
		case r.downloads <- struct{}{}:
			defer func() { <-r.downloads }()
		case <-req.Context().Done():
			return
		}
	}
	transaction := r.db.View
	if req.Method != "GET" && req.Method != "HEAD" {
		transaction = r.db.Update
	}
	if req.Method == "POST" || req.Method == "PUT" {
		raw, err = io.ReadAll(req.Body)
		if err != nil {
			w.WriteHeader(413)
			return
		}
	}
	var result any
	status := 200
	err = transaction(func(tx *bolt.Tx) error {
		b := tx.Bucket(id[:])
		if b == nil {
			status = 404
			return nil
		}
		v, err := load(b)
		if err != nil {
			return err
		}
		if v.ErasedAt != "" {
			status = 410
			return nil
		}
		switch req.Method {
		case "DELETE":
			if err := v.unindex(tx.Bucket(historyBucket)); err != nil {
				return err
			}
			if err := tx.DeleteBucket(id[:]); err != nil {
				return err
			}
			empty, err := tx.CreateBucket(id[:])
			if err != nil {
				return err
			}
			status = 204
			return save(empty, record{Submission: legacy.Submission{Receipt: v.Receipt}, ErasedAt: time.Now().UTC().Format(time.RFC3339Nano)})
		case "POST":
			result, status, err = v.addNote(b, raw)
			return err
		case "GET", "HEAD", "PUT":
			if req.PathValue("part") == "" {
				result = v.Submission
				return nil
			}
			result, status, err = v.artifact(b, req, raw)
			return err
		default:
			return errors.New("unexpected method")
		}
	})
	if err != nil {
		w.WriteHeader(500)
		return
	}
	if status != 200 {
		w.WriteHeader(status)
		return
	}
	if data, ok := result.([]byte); ok {
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("Content-Disposition", "attachment; filename=evidence.bin")
		w.Write(data)
		return
	}
	respond(w, result)
}

func (v *record) addNote(b *bolt.Bucket, raw []byte) (any, int, error) {
	n, err := legacy.ParseNote(raw)
	if err != nil {
		return nil, 422, nil
	}
	for _, old := range v.Notes {
		if old.ID == n.ID {
			if old != n {
				return nil, 409, nil
			}
			return old, 200, nil
		}
	}
	if len(v.Notes) >= maxNotes {
		return nil, 413, nil
	}
	v.Notes = append(v.Notes, n)
	encoded, err := json.Marshal(v.Notes)
	if err != nil {
		return nil, 500, err
	}
	if len(encoded) > maxNoteBytes {
		return nil, 413, nil
	}
	v.Review.ScanText([]byte(n.Message))
	return n, 200, save(b, *v)
}

func (v *record) artifact(b *bolt.Bucket, req *http.Request, raw []byte) (any, int, error) {
	part, err := uuid.Parse(req.PathValue("part"))
	if err != nil {
		return nil, 422, nil
	}
	i := slices.IndexFunc(v.Manifest.Artifacts, func(a legacy.Artifact) bool { return a.ID == part })
	if i < 0 {
		return nil, 404, nil
	}
	a := v.Manifest.Artifacts[i]
	progress := &v.Transfers[i]
	if req.Method != "PUT" {
		if !progress.Complete {
			return nil, 409, nil
		}
		data, err := payload(b, a)
		return data, 200, err
	}
	offset, err := strconv.ParseInt(req.URL.Query().Get("offset"), 10, 64)
	if err != nil || offset < 0 {
		return nil, 422, nil
	}
	if offset != progress.Offset || len(raw) == 0 || int64(len(raw)) > a.Size-offset {
		return nil, 409, nil
	}
	if err = appendChunk(b, part, offset, raw); errors.Is(err, errDigest) {
		return v.resetUpload(b, progress)
	} else if err != nil {
		return nil, 500, err
	}
	progress.Offset += int64(len(raw))
	if progress.Offset == a.Size {
		data, err := payload(b, a)
		if errors.Is(err, errDigest) {
			return v.resetUpload(b, progress)
		}
		if err != nil {
			return nil, 500, err
		}
		progress.Complete = true
		v.screen(a, data)
	}
	return *progress, 200, save(b, *v)
}

// Commit the reset even though this HTTP request failed.
func (v *record) resetUpload(b *bolt.Bucket, progress *legacy.Transfer) (any, int, error) {
	progress.Offset = 0
	if err := clearChunks(b, progress.ID); err != nil {
		return nil, 500, err
	}
	return nil, 422, save(b, *v)
}

var errDigest = errors.New("digest mismatch")

func payload(b *bolt.Bucket, a legacy.Artifact) ([]byte, error) {
	data := make([]byte, 0, a.Size)
	c := b.Cursor()
	for k, v := c.Seek(a.ID[:]); bytes.HasPrefix(k, a.ID[:]); k, v = c.Next() {
		if len(k) != 24 || binary.BigEndian.Uint64(k[16:]) != uint64(len(data)) || len(v) == 0 || int64(len(v)) > a.Size-int64(len(data)) {
			return nil, errDigest
		}
		data = append(data, v...)
	}
	if int64(len(data)) != a.Size || fmt.Sprintf("%x", sha256.Sum256(data)) != a.SHA256 {
		return nil, errDigest
	}
	return data, nil
}

func clearChunks(b *bolt.Bucket, id uuid.UUID) error {
	c := b.Cursor()
	for k, _ := c.Seek(id[:]); bytes.HasPrefix(k, id[:]); k, _ = c.Seek(id[:]) {
		if err := c.Delete(); err != nil {
			return err
		}
	}
	return nil
}
