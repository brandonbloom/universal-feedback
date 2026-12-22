package legacy

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"time"

	"github.com/google/uuid"
)

// Client delivers to one origin. Set HTTP to customize transport or authentication.
type Client struct {
	Origin string
	HTTP   *http.Client
}

func (c Client) validateOrigin() error {
	u, err := url.Parse(c.Origin)
	if err != nil || u.Hostname() == "" || u.User != nil || strings.ContainsAny(c.Origin, "?#") ||
		(u.EscapedPath() != "" && u.EscapedPath() != "/") {
		return errors.New("expected a receiver origin")
	}
	local := u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1" || u.Hostname() == "::1"
	if u.Scheme != "https" && !(local && u.Scheme == "http") {
		return errors.New("use HTTPS or loopback HTTP")
	}
	return nil
}

func (c Client) call(ctx context.Context, method string, path string, body any, out any) error {
	if err := c.validateOrigin(); err != nil {
		return err
	}
	var reader io.Reader
	kind := "application/json"
	if raw, ok := body.([]byte); ok {
		reader = bytes.NewReader(raw)
		kind = "application/octet-stream"
	} else if body != nil {
		data, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(data)
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimSuffix(c.Origin, "/")+"/ufb"+path, reader)
	if err != nil {
		return err
	}
	if body != nil {
		req.Header.Set("Content-Type", kind)
	}
	client := http.Client{Timeout: 30 * time.Second}
	if c.HTTP != nil {
		client = *c.HTTP
	}
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	res, err := client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return StatusError(res.StatusCode)
	}
	const limit = 32 << 20
	raw, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil {
		return err
	}
	if len(raw) > limit {
		return errors.New("oversized receiver response")
	}
	return json.Unmarshal(raw, out)
}

// StatusError is a non-success HTTP status returned by the receiver.
type StatusError int

func (e StatusError) Error() string {
	return fmt.Sprintf("receiver returned %d %s", e, http.StatusText(int(e)))
}

// Privacy fetches receiver-side checks for an accepted submission.
func (c Client) Privacy(ctx context.Context, id uuid.UUID) ([]PrivacyCheck, error) {
	var checks []PrivacyCheck
	if err := c.call(ctx, "GET", "/submissions/"+id.String()+"/privacy", nil, &checks); err != nil {
		return nil, err
	}
	if len(checks) == 0 || checks[0].Location != "manifest" {
		return nil, errors.New("missing manifest review")
	}
	for i, v := range checks {
		if (i == 0 && v.Index != 0) ||
			(i > 0 && (v.Index < 1 || (v.Location != "attachment" && v.Location != "note"))) ||
			(v.Status != "screened" && v.Status != "pending" && v.Status != "unchecked") {
			return nil, errors.New("unexpected privacy check")
		}
	}
	return checks, nil
}

// Capabilities describes the receiver's wire version, upload limits and optional operations.
type Capabilities struct {
	Version    string   `json:"ufb"`
	MaxBytes   int64    `json:"maxBytes"`
	ChunkBytes int64    `json:"chunkBytes"`
	Features   []string `json:"features"`
}

// Capabilities discovers limits without submitting a report.
func (c Client) Capabilities(ctx context.Context) (Capabilities, error) {
	var caps Capabilities
	err := c.call(ctx, "GET", "", nil, &caps)
	return caps, err
}

// Submit sends the declaration only. Reuse the same manifest for retries.
func (c Client) Submit(ctx context.Context, m Manifest) (Receipt, error) {
	var r Receipt
	if err := m.Validate(); err != nil {
		return r, err
	}
	if m.Artifacts == nil {
		m.Artifacts = []Artifact{}
	}
	err := c.call(ctx, "POST", "/submissions", m, &r)
	if err != nil {
		return Receipt{}, err
	}
	if !r.validFor(m.ID) {
		return Receipt{}, errors.New("unexpected receipt")
	}
	return r, nil
}

func (r Receipt) validFor(id uuid.UUID) bool {
	t, err := time.Parse(time.RFC3339Nano, r.Received)
	_, offset := t.Zone()
	return err == nil && offset == 0 && r.ID == id
}

type wireTransfer Transfer

func (t *wireTransfer) UnmarshalJSON(data []byte) error {
	obj, err := fields(data, "id", "offset", "complete")
	if err != nil {
		return err
	}
	if len(obj) != 3 || string(obj["offset"]) == "null" || string(obj["complete"]) == "null" {
		return errors.New("incomplete transfer state")
	}
	return json.Unmarshal(data, (*Transfer)(t))
}

// Read fetches one submission and validates all offsets against its inventory.
func (c Client) Read(ctx context.Context, id uuid.UUID) (Submission, error) {
	var response struct {
		Receipt
		Manifest  json.RawMessage `json:"manifest"`
		Transfers []wireTransfer  `json:"transfers"`
		Notes     []Note          `json:"notes"`
	}
	if err := c.call(ctx, "GET", "/submissions/"+id.String(), nil, &response); err != nil {
		return Submission{}, err
	}
	m, err := ParseManifest(response.Manifest)
	if err != nil {
		return Submission{}, err
	}
	if !response.validFor(id) || m.ID != id || len(response.Transfers) != len(m.Artifacts) {
		return Submission{}, errors.New("unexpected submission")
	}
	sizes := make(map[uuid.UUID]int64, len(m.Artifacts))
	for _, a := range m.Artifacts {
		sizes[a.ID] = a.Size
	}
	s := Submission{
		Receipt:   response.Receipt,
		Manifest:  m,
		Notes:     response.Notes,
		Transfers: make([]Transfer, len(response.Transfers)),
	}
	for i, t := range response.Transfers {
		size, ok := sizes[t.ID]
		if !ok || t.Offset < 0 || t.Offset > size || t.Complete != (t.Offset == size) {
			return Submission{}, errors.New("invalid transfer state")
		}
		delete(sizes, t.ID)
		s.Transfers[i] = Transfer(t)
	}
	return s, nil
}

// History lists recent reports from a trusted inbox.
func (c Client) History(ctx context.Context) ([]Submission, error) {
	var items []Submission
	err := c.call(ctx, "GET", "/submissions", nil, &items)
	return items, err
}

// Append posts a note. Reuse the note ID for retries.
func (c Client) Append(ctx context.Context, id uuid.UUID, n Note) error {
	if n.ID == uuid.Nil || !valid(n.Message, 16384) {
		return errors.New("invalid note")
	}
	var got Note
	if err := c.call(ctx, "POST", "/submissions/"+id.String()+"/notes", n, &got); err != nil {
		return err
	}
	if got != n {
		return errors.New("unexpected note")
	}
	return nil
}

// Resume streams remaining bytes of a submitted bundle from the receiver's offsets.
func (c Client) Resume(ctx context.Context, b *Bundle) error {
	return c.ResumeWithProgress(ctx, b, nil)
}

// Progress counts receiver-confirmed bytes across the whole submission.
type Progress struct {
	Confirmed int64
	Total     int64
}

// ResumeWithProgress reports the initial remote state and each checked acknowledgment
// synchronously. A message-only bundle needs no receiver read.
func (c Client) ResumeWithProgress(ctx context.Context, b *Bundle, notify func(Progress)) error {
	if b.isClosed() {
		return fs.ErrClosed
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	m := b.manifest
	if len(m.Artifacts) == 0 {
		return nil
	}
	s, err := c.Read(ctx, m.ID)
	if err != nil {
		return err
	}
	// Both manifests have passed ParseManifest, including its defaults.
	if !reflect.DeepEqual(s.Manifest, m) {
		return errors.New("submitted manifest differs from bundle")
	}
	offsets := map[uuid.UUID]int64{}
	var p Progress
	for _, t := range s.Transfers {
		offsets[t.ID] = t.Offset
		p.Confirmed += t.Offset
	}
	for _, a := range m.Artifacts {
		p.Total += a.Size
	}
	advance := func(n int64) {
		p.Confirmed += n
		if notify != nil {
			notify(p)
		}
	}
	advance(0)
	for _, a := range m.Artifacts {
		if err := ctx.Err(); err != nil {
			return err
		}
		offset := offsets[a.ID]
		if offset == a.Size {
			continue
		}
		f, err := b.Open(a.Path())
		if err != nil {
			return err
		}
		if err = errors.Join(c.upload(ctx, m.ID, a, f, offset, advance), f.Close()); err != nil {
			return err
		}
	}
	return nil
}

func (c Client) upload(ctx context.Context, id uuid.UUID, a Artifact, f fs.File, offset int64, advance func(int64)) error {
	if _, err := io.CopyN(io.Discard, f, offset); err != nil {
		return err
	}
	buf := make([]byte, min(int64(ChunkSize), a.Size-offset))
	for offset < a.Size {
		if err := ctx.Err(); err != nil {
			return err
		}
		data := buf[:min(int64(len(buf)), a.Size-offset)]
		if _, err := io.ReadFull(f, data); err != nil {
			return err
		}
		path := fmt.Sprintf("/submissions/%s/artifacts/%s?offset=%d", id, a.ID, offset)
		var t wireTransfer
		if err := c.call(ctx, "PUT", path, data, &t); err != nil {
			return err
		}
		offset += int64(len(data))
		if t.ID != a.ID || t.Offset != offset || t.Complete != (offset == a.Size) {
			return errors.New("unexpected transfer acknowledgment")
		}
		advance(int64(len(data)))
	}
	return nil
}
