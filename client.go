package ufb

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
	"strings"
	"time"

	"github.com/google/uuid"
)

// Client delivers to one origin. Set HTTP to customize transport or authentication.
type Client struct {
	Origin string
	HTTP   *http.Client
}

func (c Client) call(ctx context.Context, method string, path string, body any, out any) error {
	u, err := url.Parse(c.Origin)
	if err != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") {
		return errors.New("expected a receiver origin")
	}
	local := u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1" || u.Hostname() == "::1"
	if u.Scheme != "https" && !(local && u.Scheme == "http") {
		return errors.New("use HTTPS or loopback HTTP")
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
		return fmt.Errorf("receiver returned %s", res.Status)
	}
	return json.NewDecoder(io.LimitReader(res.Body, 32<<20)).Decode(out)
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
	if err == nil && (r.ID != m.ID || r.Received == "") {
		err = errors.New("unexpected receipt")
	}
	return r, err
}

// Read fetches one submission with its current transfer offsets.
func (c Client) Read(ctx context.Context, id uuid.UUID) (Submission, error) {
	var s Submission
	err := c.call(ctx, "GET", "/submissions/"+id.String(), nil, &s)
	if err == nil && (s.ID != id || s.Manifest.ID != id) {
		err = errors.New("unexpected submission")
	}
	return s, err
}

// History lists recent reports from a trusted inbox.
func (c Client) History(ctx context.Context) ([]Submission, error) {
	var items []Submission
	err := c.call(ctx, "GET", "/submissions", nil, &items)
	return items, err
}

// Append posts a note. Reuse the note ID for retries.
func (c Client) Append(ctx context.Context, id uuid.UUID, n Note) error {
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
	m := b.manifest
	if len(m.Artifacts) == 0 {
		return nil
	}
	s, err := c.Read(ctx, m.ID)
	if err != nil {
		return err
	}
	for _, a := range m.Artifacts {
		offset := int64(-1)
		for _, t := range s.Transfers {
			if t.ID == a.ID {
				offset = t.Offset
			}
		}
		if offset < 0 || offset > a.Size {
			return errors.New("invalid transfer state")
		}
		if offset == a.Size {
			continue
		}
		f, err := b.Open(a.Path())
		if err != nil {
			return err
		}
		if err = errors.Join(c.upload(ctx, m.ID, a, f, offset), f.Close()); err != nil {
			return err
		}
	}
	return nil
}

func (c Client) upload(ctx context.Context, id uuid.UUID, a Artifact, f fs.File, offset int64) error {
	if _, err := io.CopyN(io.Discard, f, offset); err != nil {
		return err
	}
	buf := make([]byte, min(int64(ChunkSize), a.Size-offset))
	for offset < a.Size {
		data := buf[:min(int64(len(buf)), a.Size-offset)]
		if _, err := io.ReadFull(f, data); err != nil {
			return err
		}
		path := fmt.Sprintf("/submissions/%s/artifacts/%s?offset=%d", id, a.ID, offset)
		var t Transfer
		if err := c.call(ctx, "PUT", path, data, &t); err != nil {
			return err
		}
		offset += int64(len(data))
		if t.ID != a.ID || t.Offset != offset || t.Complete != (offset == a.Size) {
			return errors.New("unexpected transfer acknowledgment")
		}
	}
	return nil
}
