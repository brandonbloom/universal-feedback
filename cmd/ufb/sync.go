package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
)

const relayOrigin = "https://feedback.fulbloom.com"

var relaySubject = regexp.MustCompile(`^[0-9a-f]{64}$`)

type syncItem struct {
	ID       uuid.UUID `json:"id"`
	Subject  string    `json:"subject"`
	Revision uuid.UUID `json:"revision"`
}

// Scope the retry key to the authenticated sender. An arbitrary remote UUID
// must never select an existing local report or its dogfood approval file.
func (i syncItem) localID() uuid.UUID {
	return uuid.NewHash(sha256.New(), i.ID, []byte(relayOrigin+"\x00"+i.Subject), 8)
}

type relaySync struct {
	remote ufb.Client
	local  ufb.Client
	state  string
}

type syncRevision struct{}

// Keep the service token on the relay connection only. Reuse the Go SDK's
// snapshot validation by translating its read path to the private sync API.
type relayTransport struct {
	origin string
	id     string
	secret string
}

func (r relayTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.URL.Scheme+"://"+req.URL.Host != r.origin || !strings.HasPrefix(req.URL.Path, "/ufb/") {
		return nil, errors.New("unexpected relay request")
	}
	req = req.Clone(req.Context())
	req.URL.Path = "/sync/" + strings.TrimPrefix(req.URL.Path, "/ufb/")
	if revision, ok := req.Context().Value(syncRevision{}).(uuid.UUID); ok {
		req.Header.Set("If-Match", `"`+revision.String()+`"`)
	}
	req.Header.Set("CF-Access-Client-Id", r.id)
	req.Header.Set("CF-Access-Client-Secret", r.secret)
	return http.DefaultTransport.RoundTrip(req)
}

func syncHTTP() *http.Client {
	return &http.Client{
		Timeout:       60 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

// Read only literal assignments. Never execute a credentials file.
func loadRelayCredentials(path string) (relayTransport, error) {
	var t relayTransport
	if path == "" {
		t.id = os.Getenv("CF_ACCESS_CLIENT_ID")
		t.secret = os.Getenv("CF_ACCESS_CLIENT_SECRET")
	} else {
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 8192 {
			return t, errors.New("expected a private regular credentials file (0600)")
		}
		f, err := os.Open(path)
		if err != nil {
			return t, err
		}
		defer f.Close()
		current, err := f.Stat()
		if err != nil || !os.SameFile(info, current) || current.Mode().Perm() != 0600 {
			return t, errors.New("credentials file changed")
		}
		data, err := io.ReadAll(io.LimitReader(f, 8193))
		if err != nil || len(data) > 8192 {
			return t, errors.New("invalid credentials file")
		}
		for _, line := range strings.Split(string(data), "\n") {
			line = strings.TrimSpace(line)
			if line == "" || strings.HasPrefix(line, "#") {
				continue
			}
			key, value, ok := strings.Cut(strings.TrimSpace(strings.TrimPrefix(line, "export ")), "=")
			if len(value) >= 2 && (value[0] == '"' || value[0] == '\'') && value[0] == value[len(value)-1] {
				value = value[1 : len(value)-1]
			}
			if !ok || value == "" || strings.ContainsAny(value, " \t\r\"'$`") {
				return t, errors.New("expected literal service credentials")
			}
			switch key {
			case "CF_ACCESS_CLIENT_ID":
				if t.id != "" {
					return t, errors.New("duplicate credential")
				}
				t.id = value
			case "CF_ACCESS_CLIENT_SECRET":
				if t.secret != "" {
					return t, errors.New("duplicate credential")
				}
				t.secret = value
			default:
				return t, errors.New("unknown credential")
			}
		}
	}
	if t.id == "" || t.secret == "" {
		return t, errors.New("set CF_ACCESS_CLIENT_ID and CF_ACCESS_CLIENT_SECRET")
	}
	return t, nil
}

func newRelaySync(origin, receiver, state, credentials string) (relaySync, error) {
	var s relaySync
	loopback := func(raw string) bool {
		u, err := url.Parse(raw)
		return err == nil && u.Scheme == "http" && u.Hostname() == "127.0.0.1" && u.Port() != "" && raw == "http://"+u.Host
	}
	if (origin != relayOrigin && !loopback(origin)) || !loopback(receiver) {
		return s, errors.New("sync requires a trusted relay and a receiver at http://127.0.0.1:PORT")
	}
	t, err := loadRelayCredentials(credentials)
	if err != nil {
		return s, err
	}
	t.origin = origin
	if !filepath.IsAbs(state) {
		return s, errors.New("sync requires an absolute private state directory")
	}
	if err := os.MkdirAll(state, 0700); err != nil {
		return s, err
	}
	info, err := os.Lstat(state)
	if err != nil || !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return s, errors.New("sync state directory must be private (0700)")
	}
	s.state = state
	s.remote = ufb.Client{
		Origin: origin,
		HTTP:   syncHTTP(),
	}
	s.remote.HTTP.Transport = t
	s.local = ufb.Client{
		Origin: receiver,
		HTTP:   syncHTTP(),
	}
	return s, nil
}

func runSync(ctx context.Context, args []string) error {
	flags := flag.NewFlagSet("sync", flag.ContinueOnError)
	receiver := flags.String("receiver", "", "local UFB receiver at http://127.0.0.1:PORT")
	state := flags.String("state", "", "private reporter directory outside the checkout")
	credentials := flags.String("credentials", "", "private file with CF_ACCESS_CLIENT_ID and CF_ACCESS_CLIENT_SECRET (default environment)")
	once := flags.Bool("once", false, "process one page without waiting")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New(usage)
	}
	s, err := newRelaySync(relayOrigin, *receiver, *state, *credentials)
	if err != nil {
		return err
	}
	const idle = 10 * time.Second
	delay := idle
	for {
		start := time.Now()
		n, err := s.pull(ctx, !*once)
		if *once {
			return err
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			delay = min(2*delay, time.Minute)
		} else {
			delay = idle
			if n > 0 {
				continue
			}
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(delay - time.Since(start)):
		}
	}
}

func syncRequest(ctx context.Context, c ufb.Client, method, path string, limit int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, method, c.Origin+"/ufb"+path, nil)
	if err != nil {
		return nil, err
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 && !(method == "POST" && res.StatusCode == 204) {
		return nil, ufb.StatusError(res.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, errors.New("oversized response")
	}
	return data, nil
}

func (s relaySync) pull(ctx context.Context, wait bool) (int, error) {
	path := "/pending"
	if wait {
		path += "?wait=20"
	}
	data, err := syncRequest(ctx, s.remote, "GET", path, 1<<20)
	if err != nil {
		return 0, fmt.Errorf("sync pending: %w", err)
	}
	var page struct {
		Items []syncItem `json:"items"`
	}
	if json.Unmarshal(data, &page) != nil || page.Items == nil {
		return 0, errors.New("invalid sync page")
	}
	var failed int
	for _, item := range page.Items {
		if err := s.importOne(ctx, item); err != nil {
			failed++
		}
	}
	if failed != 0 {
		return len(page.Items), fmt.Errorf("sync: %d report(s) pending retry", failed)
	}
	return len(page.Items), nil
}

func (s relaySync) importOne(ctx context.Context, item syncItem) error {
	if item.ID == uuid.Nil || item.Revision == uuid.Nil || !relaySubject.MatchString(item.Subject) {
		return errors.New("invalid relay identity")
	}
	ctx = context.WithValue(ctx, syncRevision{}, item.Revision)
	remote, err := s.remote.Read(ctx, item.ID)
	if err != nil {
		return err
	}
	if len(remote.Notes) != 0 {
		return errors.New("unexpected notes")
	}
	for _, t := range remote.Transfers {
		if !t.Complete {
			return errors.New("incomplete transfer")
		}
	}
	path := "/submissions/" + item.ID.String()
	m := remote.Manifest
	m.ID = item.localID()
	d := ufb.Draft{
		Manifest: m,
		Parts:    make(map[uuid.UUID][]byte),
	}
	for _, a := range m.Artifacts {
		data, err := syncRequest(ctx, s.remote, "GET", path+"/"+a.Path(), a.Size)
		if err != nil {
			return err
		}
		d.Parts[a.ID] = data
	}
	if err := s.deliver(ctx, &d); err != nil {
		return err
	}
	if err := s.record(item, m); err != nil {
		return err
	}
	_, err = syncRequest(ctx, s.remote, "POST", path+"/ack", 4096)
	return err
}

func (s relaySync) deliver(ctx context.Context, d *ufb.Draft) error {
	// Validate every remote digest before exposing even a partial local report.
	file, err := os.CreateTemp(s.state, ".import-*.ufb")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if err := errors.Join(d.WriteToZIP(file), file.Close()); err != nil {
		return err
	}
	b, err := ufb.OpenBundle(file.Name())
	if err != nil {
		return err
	}
	defer b.Close()
	m := d.Manifest
	if !reflect.DeepEqual(b.Manifest(), m) {
		return errors.New("bundle manifest changed")
	}
	if _, err := s.local.Submit(ctx, m); err != nil {
		return err
	}
	if err := s.local.Resume(ctx, b); err != nil {
		return err
	}
	got, err := s.local.Read(ctx, m.ID)
	if err != nil {
		return err
	}
	if !reflect.DeepEqual(got.Manifest, m) {
		return errors.New("stored manifest mismatch")
	}
	for _, t := range got.Transfers {
		if !t.Complete {
			return errors.New("incomplete local transfer")
		}
	}
	for _, a := range m.Artifacts {
		data, err := syncRequest(ctx, s.local, "GET", "/submissions/"+m.ID.String()+"/"+a.Path(), a.Size)
		if err != nil {
			return err
		}
		if !bytes.Equal(data, d.Parts[a.ID]) {
			return errors.New("stored artifact mismatch")
		}
	}
	return nil
}

// Keep provenance outside reporter-controlled metadata and local approvals.
func (s relaySync) record(item syncItem, m ufb.Manifest) error {
	manifest, err := json.Marshal(m)
	if err != nil {
		return err
	}
	entry := struct {
		syncItem
		ManifestSHA256 string `json:"localManifestSHA256"`
	}{
		syncItem:       item,
		ManifestSHA256: fmt.Sprintf("%x", sha256.Sum256(manifest)),
	}
	file, err := os.CreateTemp(s.state, ".source-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if err := errors.Join(json.NewEncoder(file).Encode(entry), file.Sync(), file.Close()); err != nil {
		return err
	}
	return os.Rename(file.Name(), filepath.Join(s.state, m.ID.String()+".json"))
}
