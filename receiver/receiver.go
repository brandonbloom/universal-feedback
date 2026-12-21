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

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// Receiver owns a transactional local database. Use only on loopback.
type Receiver struct {
	db  *bolt.DB
	mux *http.ServeMux
}

type record struct {
	ufb.Submission
	Review   ufb.Screening
	ErasedAt string
}

var metadata = []byte("report")

// Open opens or creates an inbox. Site may be nil for API-only operation.
func Open(path string, site http.Handler) (*Receiver, error) {
	db, err := bolt.Open(path, 0600, &bolt.Options{Timeout: time.Second})
	if err != nil {
		return nil, err
	}
	r := &Receiver{db: db, mux: http.NewServeMux()}
	r.mux.HandleFunc("GET /ufb", func(w http.ResponseWriter, req *http.Request) {
		respond(w, ufb.Capabilities{
			Version:    ufb.Version,
			MaxBytes:   ufb.MaxBytes,
			ChunkBytes: ufb.ChunkSize,
			Features:   []string{"history", "offset-upload", "notes", "excision", "privacy-review"},
		})
	})
	r.mux.HandleFunc("GET /ufb/submissions", r.history)
	r.mux.HandleFunc("POST /ufb/submissions", r.accept)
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

// ServeHTTP rejects foreign hosts and cross-origin browser requests.
func (r *Receiver) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	host, _, err := net.SplitHostPort(req.Host)
	if err != nil {
		host = req.Host
	}
	origin := req.Header.Get("Origin")
	if (host != "localhost" && host != "127.0.0.1" && host != "::1") || (origin != "" && origin != "http://"+req.Host) || req.Header.Get("Sec-Fetch-Site") == "cross-site" {
		w.WriteHeader(403)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; img-src 'self' blob: data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; object-src 'none'")
	if req.Method == "POST" || req.Method == "PUT" {
		limit := int64(ufb.MaxManifest)
		if req.Method == "PUT" {
			limit = ufb.ChunkSize
		}
		if req.ContentLength < 0 || req.ContentLength > limit {
			w.WriteHeader(413)
			return
		}
		req.Body = http.MaxBytesReader(w, req.Body, limit)
	}
	r.mux.ServeHTTP(w, req)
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
	err := json.Unmarshal(b.Get(metadata), &v)
	return v, err
}

func (r *Receiver) accept(w http.ResponseWriter, req *http.Request) {
	raw, err := io.ReadAll(req.Body)
	if err != nil {
		w.WriteHeader(413)
		return
	}
	m, err := ufb.ParseManifest(raw)
	if err != nil {
		w.WriteHeader(422)
		return
	}
	var receipt ufb.Receipt
	status := 200
	err = r.db.Update(func(tx *bolt.Tx) error {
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
				if !bytes.Equal(old, next) {
					status = 409
				}
			}
			return nil
		}
		b, err := tx.CreateBucket(m.ID[:])
		if err != nil {
			return err
		}
		receipt = ufb.Receipt{ID: m.ID, Received: time.Now().UTC().Format("2006-01-02T15:04:05.000000000Z")}
		v := record{Submission: ufb.Submission{
			Receipt:   receipt,
			Manifest:  m,
			Notes:     []ufb.Note{},
			Transfers: []ufb.Transfer{},
		}}
		v.Review.ScanText(raw)
		for _, a := range m.Artifacts {
			v.Transfers = append(v.Transfers, ufb.Transfer{ID: a.ID})
		}
		return save(b, v)
	})
	if err != nil {
		w.WriteHeader(500)
	} else if status != 200 {
		w.WriteHeader(status)
	} else {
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
	reports := []ufb.Submission{}
	err := r.db.View(func(tx *bolt.Tx) error {
		return tx.ForEach(func(_ []byte, b *bolt.Bucket) error {
			v, err := load(b)
			if err == nil && v.ErasedAt == "" {
				reports = append(reports, v.Submission)
			}
			return err
		})
	})
	if err != nil {
		w.WriteHeader(500)
		return
	}
	slices.SortFunc(reports, func(a, b ufb.Submission) int { return strings.Compare(b.Received, a.Received) })
	respond(w, reports[:min(limit, len(reports))])
}

func (r *Receiver) report(w http.ResponseWriter, req *http.Request) {
	id, err := uuid.Parse(req.PathValue("id"))
	if err != nil {
		w.WriteHeader(422)
		return
	}
	var raw []byte
	transaction := r.db.View
	if req.Method != "GET" && req.Method != "HEAD" {
		transaction = r.db.Update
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
			if err := tx.DeleteBucket(id[:]); err != nil {
				return err
			}
			empty, err := tx.CreateBucket(id[:])
			if err != nil {
				return err
			}
			status = 204
			return save(empty, record{Submission: ufb.Submission{Receipt: v.Receipt}, ErasedAt: time.Now().UTC().Format(time.RFC3339Nano)})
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
	n, err := ufb.ParseNote(raw)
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
	v.Notes = append(v.Notes, n)
	v.Review.ScanText([]byte(n.Message))
	return n, 200, save(b, *v)
}

func (v *record) artifact(b *bolt.Bucket, req *http.Request, raw []byte) (any, int, error) {
	part, err := uuid.Parse(req.PathValue("part"))
	if err != nil {
		return nil, 422, nil
	}
	i := slices.IndexFunc(v.Manifest.Artifacts, func(a ufb.Artifact) bool { return a.ID == part })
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
	// Big-endian offsets preserve byte order during cursor iteration.
	if err = b.Put(binary.BigEndian.AppendUint64(part[:], uint64(offset)), raw); err != nil {
		return nil, 500, err
	}
	progress.Offset += int64(len(raw))
	if progress.Offset == a.Size {
		data, err := payload(b, a)
		if errors.Is(err, errDigest) {
			// Commit the reset even though this HTTP request failed.
			progress.Offset = 0
			if err := clearChunks(b, part); err != nil {
				return nil, 500, err
			}
			return nil, 422, save(b, *v)
		}
		if err != nil {
			return nil, 500, err
		}
		progress.Complete = true
		v.Review.ScanFile(a, data)
	}
	return *progress, 200, save(b, *v)
}

var errDigest = errors.New("digest mismatch")

func payload(b *bolt.Bucket, a ufb.Artifact) ([]byte, error) {
	data := make([]byte, 0, a.Size)
	c := b.Cursor()
	for k, v := c.Seek(a.ID[:]); bytes.HasPrefix(k, a.ID[:]); k, v = c.Next() {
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
