package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
	"github.com/urfave/cli/v3"
)

const relayOrigin = "https://feedback.fulbloom.com"

// relay talks to the tracker's private API with the service token.
type relay struct {
	origin string
	id     string
	secret string
}

// Read only literal assignments. Never execute a credentials file.
func loadRelayCredentials(path string) (relay, error) {
	var t relay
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

func (r relay) request(ctx context.Context, method, path, revision string, body any, limit int64) ([]byte, error) {
	var content io.Reader
	if body != nil {
		data, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		content = bytes.NewReader(data)
	}
	req, err := http.NewRequestWithContext(ctx, method, r.origin+"/sync/"+path, content)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if revision != "" {
		req.Header.Set("If-Match", `"`+revision+`"`)
	}
	req.Header.Set("CF-Access-Client-Id", r.id)
	req.Header.Set("CF-Access-Client-Secret", r.secret)
	client := http.Client{
		Timeout:       60 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	res, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("the tracker answered %d", res.StatusCode)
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

func trackerCommand() *cli.Command {
	var credentials string
	command := func(name, usage, args string, least, most int) *cli.Command {
		return &cli.Command{Name: name, Usage: usage, ArgsUsage: args, Action: takes(least, most, func(ctx context.Context, cmd *cli.Command) error {
			r, err := loadRelayCredentials(credentials)
			if err != nil {
				return err
			}
			r.origin = relayOrigin
			return r.command(ctx, append([]string{name}, cmd.Args().Slice()...), os.Stdin, os.Stdout)
		})}
	}
	return &cli.Command{Name: "tracker", Category: project, Usage: "work on the reports in the private tracker",
		Flags: []cli.Flag{&cli.StringFlag{Name: "credentials", Usage: "private service credentials `FILE`", DefaultText: "environment", Destination: &credentials}},
		Commands: []*cli.Command{
			command("list", "list reports, oldest first", "[AFTER_REVISION]", 0, 1),
			command("read", "print a screened report", "ID REVISION", 2, 2),
			command("preview", "print a screened file, or write a screened image", "ID REVISION FILE_NUMBER [PNG_OUTPUT]", 3, 4),
			command("download", "write a raw, unscreened file", "ID REVISION FILE_NUMBER OUTPUT", 4, 4),
			command("ask", "ask the reporter the question on stdin", "ID REVISION", 2, 2),
			command("status", "change the status", "ID REVISION STATUS", 3, 3),
		},
		Action: group}
}

var errArguments = errors.New("wrong arguments (see ufb tracker --help)")

type trackerStatus struct {
	Revision uuid.UUID `json:"revision"`
	Status   string    `json:"status"`
}

type trackerItem struct {
	trackerStatus
	ID       uuid.UUID `json:"id"`
	Ref      string    `json:"ref"`
	Received time.Time `json:"received"`
	// Missing counts files that haven't arrived.
	Missing int `json:"missing"`
}

type trackerPage struct {
	Items []trackerItem `json:"items"`
	Next  *uuid.UUID    `json:"next,omitempty"`
}

type trackerFile struct {
	Path    string `json:"path"`
	Size    int64  `json:"size"`
	SHA256  string `json:"sha256"`
	Missing bool   `json:"missing"`
	// reply is the ID of the message that brought the file, if it wasn't the report.
	reply string
}

// address is where to download the file, under the address of its report.
func (f trackerFile) address() string {
	address := "/files/" + url.PathEscape(f.Path)
	if f.reply != "" {
		address = "/messages/" + url.PathEscape(f.reply) + address
	}
	return address
}

func (f trackerFile) evidence() queueFile {
	return queueFile{mediaType: evidenceMedia[strings.ToLower(filepath.Ext(f.Path))], size: f.Size,
		reviewed: strings.HasPrefix(f.Path, "attachments/")}
}

func validStatus(status string) bool {
	switch status {
	case "received", "in_progress", "needs_info", "resolved", "closed":
		return true
	default:
		return false
	}
}

func parseTrackerID(text string) (string, error) {
	id, err := uuid.Parse(text)
	if err != nil || id == uuid.Nil {
		return "", errors.New("expected an ID or revision from the list")
	}
	return id.String(), nil
}

func (r relay) command(ctx context.Context, args []string, in io.Reader, out io.Writer) error {
	enc := json.NewEncoder(out)
	if len(args) > 0 && args[0] == "list" && len(args) <= 2 {
		path := "reports"
		if len(args) == 2 {
			after, err := parseTrackerID(args[1])
			if err != nil {
				return err
			}
			path += "?after=" + after
		}
		data, err := r.request(ctx, "GET", path, "", nil, 1<<20)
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
		return errArguments
	}
	id, err := parseTrackerID(args[1])
	if err != nil {
		return err
	}
	rev, err := parseTrackerID(args[2])
	if err != nil {
		return err
	}
	path := "reports/" + id
	change := func(name, want string, body any) error {
		data, err := r.request(ctx, "POST", path+"/"+name, rev, body, 4096)
		if err != nil {
			return err
		}
		var result trackerStatus
		if json.Unmarshal(data, &result) != nil || result.Revision == uuid.Nil || result.Status != want {
			return errors.New("invalid tracker response")
		}
		return enc.Encode(result)
	}
	switch {
	case args[0] == "ask" && len(args) == 3:
		raw, err := io.ReadAll(io.LimitReader(in, 16385))
		question := strings.TrimSpace(string(raw))
		if err != nil || len(raw) > 16384 || question == "" || !utf8.Valid(raw) || utf8.RuneCountInString(question) > 4096 || scrubEvidenceText([]byte(question)).Text != question {
			return errors.New("expected a short plain question without sensitive information on stdin")
		}
		return change("messages", "needs_info", map[string]string{"text": question})
	case args[0] == "status" && len(args) == 4 && validStatus(args[3]):
		return change("status", args[3], map[string]string{"status": args[3]})
	case args[0] == "status":
		return errors.New("expected received, in_progress, needs_info, resolved or closed")
	case args[0] == "read" && len(args) == 3,
		args[0] == "preview" && (len(args) == 4 || len(args) == 5),
		args[0] == "download" && len(args) == 5:
	default:
		return errArguments
	}

	raw, err := r.request(ctx, "GET", path, rev, nil, 8<<20)
	if err != nil {
		return err
	}
	var s struct {
		trackerStatus
		ID       string        `json:"id"`
		Markdown string        `json:"markdown"`
		Files    []trackerFile `json:"files"`
		Messages []struct {
			ufb.Message
			Files []trackerFile `json:"files"`
		} `json:"messages"`
	}
	if json.Unmarshal(raw, &s) != nil || s.ID != id || s.Revision.String() != rev || !validStatus(s.Status) {
		return errors.New("invalid snapshot")
	}
	// Files that came with replies are numbered after the report's own.
	added := make([][]int, len(s.Messages))
	for i, m := range s.Messages {
		for _, f := range m.Files {
			f.reply = m.ID
			s.Files = append(s.Files, f)
			added[i] = append(added[i], len(s.Files))
		}
	}
	report, err := ufb.ReadMarkdown([]byte(s.Markdown))
	if err != nil {
		return errors.New("invalid report")
	}
	if args[0] == "read" {
		type file struct {
			Index   int    `json:"index"`
			Kind    string `json:"kind"`
			Size    int64  `json:"size"`
			Missing bool   `json:"missing,omitempty"`
		}
		type message struct {
			From  string         `json:"from"`
			Text  evidenceResult `json:"text"`
			Files []int          `json:"files,omitempty"`
		}
		result := struct {
			trackerStatus
			Message  evidenceResult `json:"message"`
			Files    []file         `json:"files"`
			Messages []message      `json:"messages,omitempty"`
		}{trackerStatus: s.trackerStatus, Message: scrubEvidenceText([]byte(report.Message)), Files: []file{}}
		// Names can hold private details, so files go by number.
		for i, f := range s.Files {
			result.Files = append(result.Files, file{i + 1, evidenceKind(f.evidence()), f.Size, f.Missing})
		}
		for i, m := range s.Messages {
			from := "reporter"
			if m.From == "team" {
				from = "team"
			}
			result.Messages = append(result.Messages, message{from, scrubEvidenceText([]byte(m.Text)), added[i]})
		}
		return enc.Encode(result)
	}
	index, err := strconv.Atoi(args[3])
	if err != nil || index < 1 || index > len(s.Files) {
		return errors.New("unknown file")
	}
	f := s.Files[index-1]
	if f.Missing {
		return errors.New("the file hasn't arrived")
	}
	kind := evidenceKind(f.evidence())
	if args[0] == "preview" {
		switch {
		case kind == "unsupported":
			return enc.Encode(withheld(previewReason(f.evidence())))
		case kind == "image" && len(args) != 5:
			return errors.New("expected private PNG output path")
		case kind == "text" && len(args) != 4:
			return errors.New("text previews use stdout")
		}
	}
	if f.Size < 0 || f.Size > 32<<20 {
		return errors.New("invalid size")
	}
	data, err := r.request(ctx, "GET", path+f.address(), rev, nil, f.Size)
	if err != nil {
		return err
	}
	if int64(len(data)) != f.Size || fmt.Sprintf("%x", sha256.Sum256(data)) != f.SHA256 {
		return errors.New("attachment mismatch")
	}
	if args[0] == "preview" {
		if kind == "text" {
			return enc.Encode(scrubEvidenceText(data))
		}
		preview := scrubEvidenceImage(ctx, f.evidence().mediaType, data)
		if preview.Kind != "image" {
			return enc.Encode(preview)
		}
		if data, err = base64.StdEncoding.DecodeString(preview.PNG); err != nil {
			return errors.New("invalid image preview")
		}
	}
	return writeTrackerFile(args[4], data)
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
