// Package sink receives feedback reports as spec/sink.md describes. It can also
// be a small tracker for one person on their own computer, as in spec/tracker.md.
package sink

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
)

// Store keeps each report in a folder that a person can open without software:
//
//	<dir>/<id>/report/feedback.md
//	<dir>/<id>/report/attachments/...
//	<dir>/<id>/receipt.json
//	<dir>/<id>/replies/<id>/...
//
// The receipt holds upload addresses, so the folder must stay private.
type Store struct {
	dir string
	mu  *sync.Mutex // Serializes changes to stored reports.
}

var idPattern = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

// Stored says how a report was kept.
type Stored struct {
	ID       string
	Number   int
	Received time.Time
	// Files are the SHA-256 of what came with the report, by path. Later files
	// aren't in it.
	Files map[string]string
	// New is false when the report was already stored.
	New bool
	// Uploads are the secrets for files that haven't arrived, by path.
	Uploads map[string]string
}

type receipt struct {
	Received time.Time         `json:"received"`
	Number   int               `json:"number"`            // Counts up from 1.
	Files    map[string]string `json:"files"`             // SHA-256 by path, without later files.
	Uploads  map[string]string `json:"uploads,omitempty"` // Upload secret by path, for later files.
}

var (
	// ErrConflict means the ID was already used for different content.
	ErrConflict = errors.New("this id was already used for a different report")
	// ErrRemoved means the report with this ID was deleted by the receiver.
	ErrRemoved = errors.New("the report with this id was removed")
	// ErrNoReport means nothing is stored under an ID.
	ErrNoReport = errors.New("there is no report at this address")
	// ErrNoUpload means an upload address is unknown.
	ErrNoUpload = errors.New("unknown upload address")
)

// OpenStore prepares a folder for reports.
func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(filepath.Join(dir, "incoming"), 0o700); err != nil {
		return nil, err
	}
	return &Store{dir: dir, mu: new(sync.Mutex)}, nil
}

func (s *Store) path(id string, parts ...string) string {
	return filepath.Join(append([]string{s.dir, id}, parts...)...)
}

// Add stores a report durably, or finds the one already stored under its ID.
func (s *Store) Add(r *ufb.Report) (*Stored, error) {
	id := r.Field("id")
	if id == "" {
		id = ufb.NewID()
	}
	staged, err := os.MkdirTemp(filepath.Join(s.dir, "incoming"), "")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(staged)
	next := receipt{Received: time.Now().UTC(), Files: map[string]string{}}
	for _, f := range r.Listed() {
		if f.Later {
			if next.Uploads == nil {
				next.Uploads = map[string]string{}
			}
			next.Uploads[f.Path] = id + "." + rand.Text()
		}
	}
	if err := next.unpack(r, filepath.Join(staged, "report")); err != nil {
		return nil, err
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := os.Lstat(s.path(id)); err == nil {
		return s.repeat(id, next, filepath.Join(staged, "report"))
	} else if !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	if next.Number, err = s.nextNumber(); err != nil {
		return nil, err
	}
	data, err := json.MarshalIndent(next, "", "  ")
	if err != nil {
		return nil, err
	}
	if _, err := writeFile(filepath.Join(staged, "receipt.json"), bytes.NewReader(data)); err != nil {
		return nil, err
	}
	if err := syncTree(staged); err != nil {
		return nil, err
	}
	if err := os.Rename(staged, s.path(id)); err != nil {
		return nil, err
	}
	stored, err := s.stored(id, &next)
	if err != nil {
		return nil, err
	}
	stored.New = true
	return stored, syncPath(s.dir)
}

// nextNumber counts removed reports too, so a number never names two reports.
func (s *Store) nextNumber() (int, error) {
	ids, err := s.ids()
	return len(ids) + 1, err
}

func (s *Store) ids() ([]string, error) {
	entries, err := os.ReadDir(s.dir)
	var ids []string
	for _, e := range entries {
		if idPattern.MatchString(e.Name()) {
			ids = append(ids, e.Name())
		}
	}
	return ids, err
}

func (r *receipt) unpack(report *ufb.Report, dir string) error {
	write := func(name string, source io.Reader) error {
		target := filepath.Join(dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(target), 0o700); err != nil {
			return err
		}
		sum, err := writeFile(target, source)
		if _, later := r.Uploads[name]; !later {
			r.Files[name] = sum
		}
		return err
	}
	if err := write(ufb.MarkdownName, bytes.NewReader(report.Markdown)); err != nil {
		return err
	}
	for _, name := range report.Paths() {
		source, err := report.Open(name)
		if err != nil {
			return err
		}
		err = write(name, source)
		source.Close()
		if err != nil {
			return err
		}
	}
	return nil
}

// repeat answers a report whose ID is taken, and takes any files that were still
// missing. The caller holds the lock.
func (s *Store) repeat(id string, next receipt, staged string) (*Stored, error) {
	old, err := s.receipt(id)
	if err != nil {
		return nil, err
	}
	if !maps.Equal(old.Files, next.Files) {
		return nil, ErrConflict
	}
	stored, err := s.stored(id, old)
	if err != nil {
		return nil, err
	}
	for path := range stored.Uploads {
		// The reader has checked its contents against the same feedback.md.
		err := s.place(id, path, filepath.Join(staged, filepath.FromSlash(path)))
		if err == nil {
			delete(stored.Uploads, path)
		} else if !errors.Is(err, fs.ErrNotExist) {
			return nil, err
		}
	}
	return stored, nil
}

// place moves a file into a stored report.
func (s *Store) place(id, path, from string) error {
	if _, err := os.Lstat(from); err != nil {
		return err
	}
	target := s.path(id, "report", filepath.FromSlash(path))
	if err := os.MkdirAll(filepath.Dir(target), 0o700); err != nil {
		return err
	}
	if err := os.Rename(from, target); err != nil {
		return err
	}
	return syncTree(s.path(id, "report"))
}

func (s *Store) stored(id string, r *receipt) (*Stored, error) {
	stored := &Stored{ID: id, Number: r.Number, Received: r.Received, Files: r.Files, Uploads: map[string]string{}}
	for path, secret := range r.Uploads {
		if _, err := os.Lstat(s.path(id, "report", filepath.FromSlash(path))); errors.Is(err, fs.ErrNotExist) {
			stored.Uploads[path] = secret
		} else if err != nil {
			return nil, err
		}
	}
	return stored, nil
}

func (s *Store) receipt(id string) (*receipt, error) {
	if !idPattern.MatchString(id) {
		return nil, ErrNoReport
	}
	if _, err := os.Lstat(s.path(id, "removed")); err == nil {
		return nil, ErrRemoved
	}
	data, err := os.ReadFile(s.path(id, "receipt.json"))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, ErrNoReport
	} else if err != nil {
		return nil, err
	}
	var r receipt
	return &r, json.Unmarshal(data, &r)
}

// Upload stores a file that was promised earlier. Repeating it is safe.
func (s *Store) Upload(secret string, body io.Reader) error {
	id, _, _ := strings.Cut(secret, ".")
	if !idPattern.MatchString(id) {
		return ErrNoUpload
	}
	want, err := s.promised(id, secret)
	if err != nil {
		return err
	}
	staged, err := os.CreateTemp(filepath.Join(s.dir, "incoming"), "")
	if err != nil {
		return err
	}
	defer os.Remove(staged.Name())
	staged.Close()
	// One byte too many is enough to tell that the size is wrong.
	sum, err := writeFile(staged.Name(), io.LimitReader(body, want.Size+1))
	if err != nil {
		return err
	}
	if sum != want.SHA256 {
		return fmt.Errorf("%w: the file doesn't match the size and sha256 in the report", ufb.ErrInvalid)
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.promised(id, secret); err != nil {
		return err // Removed while the file was arriving.
	}
	return s.place(id, want.Path, staged.Name())
}

// promised finds the file an upload secret belongs to.
func (s *Store) promised(id, secret string) (ufb.File, error) {
	r, err := s.receipt(id)
	if errors.Is(err, ErrNoReport) {
		return ufb.File{}, ErrNoUpload
	} else if err != nil {
		return ufb.File{}, err
	}
	for path, have := range r.Uploads {
		if subtle.ConstantTimeCompare([]byte(have), []byte(secret)) != 1 {
			continue
		}
		data, err := os.ReadFile(s.path(id, "report", ufb.MarkdownName))
		if err != nil {
			return ufb.File{}, err
		}
		report, err := ufb.ParseMarkdown(data)
		if err != nil {
			return ufb.File{}, err
		}
		if i := slices.IndexFunc(report.Later, func(f ufb.File) bool { return f.Path == path }); i >= 0 {
			return report.Later[i], nil
		}
	}
	return ufb.File{}, ErrNoUpload
}

// Remove deletes a report's contents and keeps only its ID, so sending it again
// can't bring it back.
func (s *Store) Remove(id string) error {
	if !idPattern.MatchString(id) {
		return fs.ErrNotExist
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.receipt(id); err != nil {
		return err
	}
	if _, err := writeFile(s.path(id, "removed"), strings.NewReader("")); err != nil {
		return err
	}
	if err := syncPath(s.path(id)); err != nil {
		return err
	}
	for _, folder := range []string{"report", "replies"} {
		if err := os.RemoveAll(s.path(id, folder)); err != nil {
			return err
		}
	}
	if err := os.Remove(s.path(id, "receipt.json")); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return syncPath(s.path(id))
}

// writeFile writes and syncs a private file and returns its SHA-256.
func writeFile(name string, source io.Reader) (string, error) {
	f, err := os.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return "", err
	}
	sum := sha256.New()
	_, err = io.Copy(io.MultiWriter(f, sum), source)
	if err == nil {
		err = f.Sync()
	}
	return hex.EncodeToString(sum.Sum(nil)), errors.Join(err, f.Close())
}

// syncTree makes the names inside a folder durable. Files are already synced.
func syncTree(dir string) error {
	return filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil || !d.IsDir() {
			return err
		}
		return syncPath(path)
	})
}

func syncPath(dir string) error {
	f, err := os.Open(dir)
	if err != nil {
		return err
	}
	return errors.Join(f.Sync(), f.Close())
}
