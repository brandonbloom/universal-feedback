package sink

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Store keeps each report in a folder that a person can open without software:
//
//	<dir>/<id>/report/feedback.md
//	<dir>/<id>/report/attachments/...
//	<dir>/<id>/receipt.json
//
// The receipt holds upload addresses, so the folder must stay private.
type Store struct {
	dir string
	mu  sync.Mutex // Serializes changes to stored reports.
}

type receipt struct {
	Received time.Time         `json:"received"`
	Files    map[string]string `json:"files"`             // SHA-256 of what was sent, by path.
	Uploads  map[string]string `json:"uploads,omitempty"` // Upload secret by path, for later files.
}

var (
	// ErrConflict means the ID was already used for different content.
	ErrConflict = errors.New("this id was already used for a different report")
	// ErrRemoved means the report with this ID was deleted by the receiver.
	ErrRemoved = errors.New("the report with this id was removed")
	// ErrNoUpload means an upload address is unknown.
	ErrNoUpload = errors.New("unknown upload address")
)

// OpenStore prepares a folder for reports.
func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(filepath.Join(dir, "incoming"), 0o700); err != nil {
		return nil, err
	}
	return &Store{dir: dir}, nil
}

func (s *Store) path(id string, parts ...string) string {
	return filepath.Join(append([]string{s.dir, id}, parts...)...)
}

// Add stores a report durably, or finds the one already stored under its ID. It
// returns the upload secrets of files that haven't arrived.
func (s *Store) Add(r *Report) (map[string]string, error) {
	id, _ := r.Fields["id"].(string)
	if id == "" {
		id = newID()
	}
	staged, err := os.MkdirTemp(filepath.Join(s.dir, "incoming"), "")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(staged)
	next := receipt{Received: time.Now().UTC(), Files: map[string]string{}}
	if err := next.unpack(r, filepath.Join(staged, "report")); err != nil {
		return nil, err
	}
	for _, f := range r.Later {
		if next.Uploads == nil {
			next.Uploads = map[string]string{}
		}
		next.Uploads[f.Path] = id + "." + rand.Text()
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

	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := os.Lstat(s.path(id)); err == nil {
		return s.repeat(id, next.Files)
	} else if !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	if err := os.Rename(staged, s.path(id)); err != nil {
		return nil, err
	}
	return next.Uploads, syncPath(s.dir)
}

func (r *receipt) unpack(report *Report, dir string) error {
	write := func(name string, source io.Reader) error {
		target := filepath.Join(dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(target), 0o700); err != nil {
			return err
		}
		sum, err := writeFile(target, source)
		r.Files[name] = sum
		return err
	}
	if err := write(markdownName, bytes.NewReader(report.Markdown)); err != nil {
		return err
	}
	for name, entry := range report.entries {
		source, err := entry.Open()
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

// repeat answers a report whose ID is taken. The caller holds the lock.
func (s *Store) repeat(id string, files map[string]string) (map[string]string, error) {
	if _, err := os.Lstat(s.path(id, "removed")); err == nil {
		return nil, ErrRemoved
	}
	old, err := s.receipt(id)
	if err != nil {
		return nil, err
	}
	if len(old.Files) != len(files) {
		return nil, ErrConflict
	}
	for path, sum := range files {
		if old.Files[path] != sum {
			return nil, ErrConflict
		}
	}
	missing := map[string]string{}
	for path, secret := range old.Uploads {
		if _, err := os.Lstat(s.path(id, "report", filepath.FromSlash(path))); errors.Is(err, fs.ErrNotExist) {
			missing[path] = secret
		} else if err != nil {
			return nil, err
		}
	}
	return missing, nil
}

func (s *Store) receipt(id string) (*receipt, error) {
	data, err := os.ReadFile(s.path(id, "receipt.json"))
	if err != nil {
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
		return invalid("the file doesn't match the size and sha256 in the report")
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.promised(id, secret); err != nil {
		return err // Removed while the file was arriving.
	}
	target := s.path(id, "report", filepath.FromSlash(want.Path))
	if err := os.MkdirAll(filepath.Dir(target), 0o700); err != nil {
		return err
	}
	if err := os.Rename(staged.Name(), target); err != nil {
		return err
	}
	return syncTree(s.path(id, "report"))
}

// promised finds the file an upload secret belongs to.
func (s *Store) promised(id, secret string) (File, error) {
	if _, err := os.Lstat(s.path(id, "removed")); err == nil {
		return File{}, ErrRemoved
	}
	r, err := s.receipt(id)
	if errors.Is(err, fs.ErrNotExist) {
		return File{}, ErrNoUpload
	} else if err != nil {
		return File{}, err
	}
	for path, have := range r.Uploads {
		if subtle.ConstantTimeCompare([]byte(have), []byte(secret)) != 1 {
			continue
		}
		data, err := os.ReadFile(s.path(id, "report", markdownName))
		if err != nil {
			return File{}, err
		}
		report, err := parseMarkdown(data)
		if err != nil {
			return File{}, err
		}
		files, err := report.files()
		if err != nil {
			return File{}, err
		}
		for _, f := range files {
			if f.Path == path {
				return f, nil
			}
		}
	}
	return File{}, ErrNoUpload
}

// Remove deletes a report's contents and keeps only its ID, so sending it again
// can't bring it back.
func (s *Store) Remove(id string) error {
	if !idPattern.MatchString(id) {
		return fs.ErrNotExist
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := os.Lstat(s.path(id)); err != nil {
		return err
	}
	if _, err := writeFile(s.path(id, "removed"), strings.NewReader("")); err != nil {
		return err
	}
	if err := syncPath(s.path(id)); err != nil {
		return err
	}
	if err := os.RemoveAll(s.path(id, "report")); err != nil {
		return err
	}
	if err := os.Remove(s.path(id, "receipt.json")); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return syncPath(s.path(id))
}

func newID() string {
	var b [16]byte
	rand.Read(b[:])
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	h := hex.EncodeToString(b[:])
	return h[:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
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
