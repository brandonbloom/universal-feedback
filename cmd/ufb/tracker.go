package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
)

const relayOrigin = "https://feedback.fulbloom.com"

type syncRevision struct{}

// Keep the service token on the relay connection only. Translate the SDK
// path to the private API before adding credentials.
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

func syncRequest(ctx context.Context, c legacy.Client, method, path string, body io.Reader, limit int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, method, c.Origin+"/ufb"+path, body)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, legacy.StatusError(res.StatusCode)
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

func runTracker(ctx context.Context, args []string) error {
	flags := flag.NewFlagSet("tracker", flag.ContinueOnError)
	credentials := flags.String("credentials", "", "private service credentials file (default environment)")
	if err := flags.Parse(args); err != nil {
		return err
	}
	transport, err := loadRelayCredentials(*credentials)
	if err != nil {
		return err
	}
	transport.origin = relayOrigin
	c := legacy.Client{Origin: relayOrigin, HTTP: syncHTTP()}
	c.HTTP.Transport = transport
	return trackerCommand(ctx, c, flags.Args(), os.Stdin, os.Stdout)
}

type trackerStatus struct {
	Revision uuid.UUID `json:"revision"`
	Status   string    `json:"status"`
}

type trackerItem struct {
	trackerStatus
	ID          uuid.UUID `json:"id"`
	Outstanding int       `json:"outstanding"`
	Received    time.Time `json:"received"`
}

type trackerPage struct {
	Items []trackerItem `json:"items"`
	Next  *uuid.UUID    `json:"next,omitempty"`
}

func validStatus(status string) bool {
	switch status {
	case "received", "in_progress", "needs_info", "resolved", "closed":
		return true
	default:
		return false
	}
}

func trackerCommand(ctx context.Context, c legacy.Client, args []string, in io.Reader, out io.Writer) error {
	enc := json.NewEncoder(out)
	if len(args) > 0 && args[0] == "list" && len(args) <= 2 {
		path := "/reports"
		if len(args) == 2 {
			after, err := uuid.Parse(args[1])
			if err != nil || after == uuid.Nil {
				return errors.New("invalid cursor")
			}
			path += "?after=" + after.String()
		}
		data, err := syncRequest(ctx, c, "GET", path, nil, 1<<20)
		if err != nil {
			return err
		}
		var page trackerPage
		if json.Unmarshal(data, &page) != nil || page.Items == nil {
			return errors.New("invalid tracker page")
		}
		for _, item := range page.Items {
			if item.ID == uuid.Nil || item.Revision == uuid.Nil || !validStatus(item.Status) || item.Received.IsZero() {
				return errors.New("invalid tracker item")
			}
		}
		return enc.Encode(page)
	}
	if len(args) < 3 {
		return errors.New(usage)
	}
	id, err := uuid.Parse(args[1])
	if err != nil || id == uuid.Nil {
		return errors.New("invalid report ID")
	}
	rev, err := uuid.Parse(args[2])
	if err != nil || rev == uuid.Nil {
		return errors.New("invalid revision")
	}
	ctx = context.WithValue(ctx, syncRevision{}, rev)
	path := "/submissions/" + id.String()
	switch args[0] {
	case "ask":
		if len(args) != 3 {
			return errors.New(usage)
		}
		raw, err := io.ReadAll(io.LimitReader(in, 16385))
		question := strings.TrimSpace(string(raw))
		if err != nil || len(raw) > 16384 || question == "" || !utf8.Valid(raw) || utf8.RuneCountInString(question) > 4096 || scrubEvidenceText([]byte(question)).Text != question {
			return errors.New("expected a short plain question without sensitive information on stdin")
		}
		body, _ := json.Marshal(map[string]string{"question": question})
		data, err := syncRequest(ctx, c, "POST", path+"/requests", bytes.NewReader(body), 4096)
		if err != nil {
			return err
		}
		var result struct {
			trackerStatus
			RequestID uuid.UUID `json:"requestId"`
		}
		if json.Unmarshal(data, &result) != nil || result.RequestID == uuid.Nil || result.Revision == uuid.Nil || result.Status != "needs_info" {
			return errors.New("invalid request response")
		}
		return enc.Encode(result)
	case "status":
		if len(args) != 4 || !validStatus(args[3]) {
			return errors.New("expected received, in_progress, needs_info, resolved or closed")
		}
		body, _ := json.Marshal(map[string]string{"status": args[3]})
		data, err := syncRequest(ctx, c, "POST", path+"/status", bytes.NewReader(body), 4096)
		if err != nil {
			return err
		}
		var result trackerStatus
		if json.Unmarshal(data, &result) != nil || result.Revision == uuid.Nil || result.Status != args[3] {
			return errors.New("invalid tracker response")
		}
		return enc.Encode(result)
	case "read":
		if len(args) != 3 {
			return errors.New(usage)
		}
	case "preview":
		if len(args) != 4 && len(args) != 5 {
			return errors.New(usage)
		}
	case "download":
		if len(args) != 5 {
			return errors.New(usage)
		}
	default:
		return errors.New(usage)
	}
	raw, err := syncRequest(ctx, c, "GET", path, nil, 32<<20)
	if err != nil {
		return err
	}
	var s struct {
		trackerStatus
		ID        uuid.UUID         `json:"id"`
		Manifest  json.RawMessage   `json:"manifest"`
		Transfers []legacy.Transfer `json:"transfers"`
		Requests  []struct {
			ID       uuid.UUID `json:"id"`
			Question string    `json:"question"`
			Reply    *string   `json:"reply"`
		} `json:"requests"`
	}
	if json.Unmarshal(raw, &s) != nil || s.ID != id || s.Revision != rev || !validStatus(s.Status) {
		return errors.New("invalid snapshot")
	}
	m, err := legacy.ParseManifest(s.Manifest)
	if err != nil || m.ID != id || len(s.Transfers) != len(m.Artifacts) {
		return errors.New("invalid tracker manifest")
	}
	sizes := make(map[uuid.UUID]int64)
	for _, a := range m.Artifacts {
		sizes[a.ID] = a.Size
	}
	for _, t := range s.Transfers {
		if size, ok := sizes[t.ID]; !ok || size != t.Offset || !t.Complete {
			return errors.New("incomplete transfer")
		}
		delete(sizes, t.ID)
	}
	if args[0] == "read" {
		type attachment struct {
			ID   uuid.UUID `json:"id"`
			Kind string    `json:"kind"`
			Size int64     `json:"size"`
		}
		type request struct {
			ID       uuid.UUID       `json:"id"`
			Question evidenceResult  `json:"question"`
			Reply    *evidenceResult `json:"reply,omitempty"`
		}
		result := struct {
			trackerStatus
			Requests []request      `json:"requests,omitempty"`
			Message  evidenceResult `json:"message"`
			Files    []attachment   `json:"files"`
		}{trackerStatus: s.trackerStatus, Message: scrubEvidenceText([]byte(m.Message)), Files: []attachment{}}
		for _, a := range m.Artifacts {
			result.Files = append(result.Files, attachment{ID: a.ID, Kind: evidenceKind(olderFile(a)), Size: a.Size})
		}
		for _, r := range s.Requests {
			v := request{ID: r.ID, Question: scrubEvidenceText([]byte(r.Question))}
			if r.Reply != nil {
				resp := scrubEvidenceText([]byte(*r.Reply))
				v.Reply = &resp
			}
			result.Requests = append(result.Requests, v)
		}
		return enc.Encode(result)
	}
	for _, a := range m.Artifacts {
		if a.ID.String() != args[3] {
			continue
		}
		if args[0] == "preview" {
			switch evidenceKind(olderFile(a)) {
			case "image":
				if len(args) != 5 {
					return errors.New("expected private PNG output path")
				}
			case "text":
				if len(args) != 4 {
					return errors.New("text previews use stdout")
				}
			default:
				return enc.Encode(withheld(previewReason(olderFile(a))))
			}
		}
		if a.Size < 0 || a.Size > 32<<20 {
			return errors.New("invalid size")
		}
		data, err := syncRequest(ctx, c, "GET", path+"/"+a.Path(), nil, a.Size)
		if err != nil {
			return err
		}
		if int64(len(data)) != a.Size || fmt.Sprintf("%x", sha256.Sum256(data)) != a.SHA256 {
			return errors.New("attachment mismatch")
		}
		if args[0] == "preview" {
			if evidenceKind(olderFile(a)) == "text" {
				return enc.Encode(scrubEvidenceText(data))
			}
			preview := scrubEvidenceImage(ctx, a.MediaType, data)
			if preview.Kind != "image" {
				return enc.Encode(preview)
			}
			data, err = base64.StdEncoding.DecodeString(preview.PNG)
			if err != nil {
				return errors.New("invalid image preview")
			}
		}
		return writeTrackerFile(args[4], data)
	}
	return errors.New("unknown attachment")
}

func writeTrackerFile(path string, data []byte) error {
	dir, err := os.Lstat(filepath.Dir(path))
	if !filepath.IsAbs(path) || err != nil || !dir.IsDir() || dir.Mode().Perm()&0077 != 0 {
		return errors.New("expected absolute output path in private directory (0700)")
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	_, err = f.Write(data)
	if err = errors.Join(err, f.Close()); err != nil {
		os.Remove(path)
	}
	return err
}
