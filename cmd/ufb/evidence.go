package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"image"
	_ "image/jpeg"
	"image/png"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type evidenceInput struct {
	ID       string `json:"id"`
	Revision string `json:"revision"`
	Index    int    `json:"index"`
}

type evidenceType struct {
	Index  int    `json:"index"`
	Type   string `json:"type"`
	Reason string `json:"reason,omitempty"`
}

type evidenceResult struct {
	Kind   string          `json:"kind"`
	Text   string          `json:"text,omitempty"`
	PNG    string          `json:"pngBase64,omitempty"`
	Reason string          `json:"reason,omitempty"`
	Count  *int            `json:"count,omitempty"`
	Items  *[]evidenceType `json:"items,omitempty"`
}

func withheld(reason string) evidenceResult {
	return evidenceResult{Kind: "withheld", Reason: reason}
}

func reviewedProfile(a legacy.Artifact) bool {
	return a.Source == "" && (a.Profile == "file" ||
		(a.Profile == "screenshot" && (a.MediaType == "image/png" || a.MediaType == "image/jpeg")))
}

func evidenceKind(a legacy.Artifact) string {
	// A MIME type alone cannot authorize previews of a diagnostic collector.
	if !reviewedProfile(a) {
		return "unsupported"
	}
	switch {
	case a.MediaType == "image/png" || a.MediaType == "image/jpeg":
		if a.Size <= 16<<20 {
			return "image"
		}
	case strings.HasPrefix(a.MediaType, "text/") || a.MediaType == "application/json" || strings.HasSuffix(a.MediaType, "+json"):
		if a.Size <= 128<<10 {
			return "text"
		}
	}
	return "unsupported"
}

// Processed decisions hide items from polling, but never establish trust.
// Explain withheld previews without exposing names, custom identifiers or file contents.
func previewReason(a legacy.Artifact) string {
	switch {
	case !reviewedProfile(a):
		return "unreviewed collector"
	case strings.HasPrefix(a.MediaType, "audio/"):
		return "audio"
	case strings.HasPrefix(a.MediaType, "video/"):
		return "video"
	case strings.HasPrefix(a.MediaType, "image/"):
		return "unsupported image format or size"
	default:
		return "unsupported type or size"
	}
}

// Recheck the local proof against the receiver's immutable report each time.
func (q feedbackQueue) trustedEvidence(ctx context.Context, in evidenceInput) (legacy.Submission, bool) {
	id, err := uuid.Parse(in.ID)
	if err != nil || id.String() != in.ID {
		return legacy.Submission{}, false
	}
	s, err := q.client.Read(ctx, id)
	if err != nil {
		return legacy.Submission{}, false
	}
	item, err := q.classify(s)
	return s, err == nil && item.Revision == in.Revision && (item.Status == "approved" || item.Status == "needs_review")
}

func (q feedbackQueue) readEvidence(ctx context.Context, _ *mcp.CallToolRequest, in evidenceInput) (*mcp.CallToolResult, evidenceResult, error) {
	s, ok := q.trustedEvidence(ctx, in)
	denied := withheld("trusted complete revision required")
	if !ok {
		return nil, denied, nil
	}
	files := s.Manifest.Artifacts
	switch {
	case in.Index == -1:
		items := make([]evidenceType, len(files))
		for i, a := range files {
			items[i] = evidenceType{Index: i + 1, Type: evidenceKind(a)}
			if items[i].Type == "unsupported" {
				items[i].Reason = previewReason(a)
			}
		}
		n := len(items)
		return nil, evidenceResult{Kind: "metadata", Count: &n, Items: &items}, nil
	case in.Index == 0:
		return nil, scrubEvidenceText([]byte(s.Manifest.Message)), nil
	case in.Index < 1 || in.Index > len(files):
		return nil, withheld("invalid index"), nil
	}
	a := files[in.Index-1]
	kind := evidenceKind(a)
	if kind == "unsupported" {
		return nil, withheld(previewReason(a)), nil
	}
	raw, ok := q.evidenceBytes(ctx, s.ID, a)
	if !ok {
		return nil, withheld("attachment verification failed"), nil
	}
	var result evidenceResult
	if kind == "image" {
		result = scrubEvidenceImage(ctx, a.MediaType, raw)
	} else {
		result = scrubEvidenceText(raw)
	}
	if _, ok := q.trustedEvidence(ctx, in); !ok {
		return nil, denied, nil
	}
	return nil, result, nil
}

func (q feedbackQueue) evidenceBytes(ctx context.Context, id uuid.UUID, a legacy.Artifact) ([]byte, bool) {
	req, err := http.NewRequestWithContext(ctx, "GET", q.client.Origin+"/ufb/submissions/"+id.String()+"/"+a.Path(), nil)
	if err != nil {
		return nil, false
	}
	client := http.Client{
		Timeout:       15 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	res, err := client.Do(req)
	if err != nil {
		return nil, false
	}
	defer res.Body.Close()
	if res.StatusCode != 200 || res.Header.Get("Content-Type") != "application/octet-stream" {
		return nil, false
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, a.Size+1))
	return data, err == nil && int64(len(data)) == a.Size && fmt.Sprintf("%x", sha256.Sum256(data)) == a.SHA256
}

var evidenceSensitive = regexp.MustCompile(`(?i)(password|passwd|credential|secret|bearer|authorization|private[ _-]?key|token|cookie|@|key["'\s]*[:=]|[a-z0-9_+/=-]{40,})`)
var evidenceKeyBlock = regexp.MustCompile(`(?i)-----\s*(BEGIN|END)\b`)

func scrubEvidenceText(data []byte) evidenceResult {
	if !utf8.Valid(data) || bytes.IndexByte(data, 0) >= 0 || evidenceKeyBlock.Match(data) {
		return withheld("binary or key material")
	}
	// Screen complete lines before applying the display bound. Never return a
	// partial credential cut off by a preview limit.
	const limit = 16 << 10
	var result strings.Builder
	for i, line := range strings.Split(string(data), "\n") {
		var scan legacy.Screening
		scan.ScanText([]byte(line))
		if len(scan.Flags) > 0 || evidenceSensitive.MatchString(line) {
			line = "[redacted]"
		} else {
			line = strings.Map(func(r rune) rune {
				if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
					return ' '
				}
				return r
			}, line)
		}
		if i != 0 {
			line = "\n" + line
		}
		if result.Len()+len(line) > limit {
			if result.Len() == 0 {
				return withheld("line too long")
			}
			return evidenceResult{Kind: "text", Text: result.String(), Reason: "preview truncated"}
		}
		result.WriteString(line)
	}
	return evidenceResult{Kind: "text", Text: result.String()}
}

type boundedPNG struct{ data bytes.Buffer }

func (p *boundedPNG) Write(b []byte) (int, error) {
	if len(b) > 8<<20-p.data.Len() {
		return 0, errors.New("image too large")
	}
	return p.data.Write(b)
}

func scrubEvidenceImage(ctx context.Context, media string, data []byte) evidenceResult {
	blocked := withheld("image scrubbing unavailable")
	helper := os.Getenv("UFB_EVIDENCE_HELPER")
	if !filepath.IsAbs(helper) {
		return blocked
	}
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || media != "image/"+format || cfg.Width > 8192 || cfg.Height > 8192 || cfg.Width*cfg.Height > 24000000 {
		return blocked
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	var out boundedPNG
	cmd := exec.CommandContext(ctx, helper)
	cmd.Env = []string{"PATH=/usr/bin:/bin"}
	cmd.WaitDelay = time.Second
	cmd.Stdin = bytes.NewReader(data)
	cmd.Stdout = &out
	if cmd.Run() != nil || ctx.Err() != nil {
		return blocked
	}
	cfg, err = png.DecodeConfig(bytes.NewReader(out.data.Bytes()))
	if err != nil || cfg.Width > 1600 || cfg.Height > 1600 {
		return blocked
	}
	// Re-encode only pixels from the approved helper, dropping any metadata.
	img, err := png.Decode(bytes.NewReader(out.data.Bytes()))
	if err != nil {
		return blocked
	}
	var clean boundedPNG
	if png.Encode(&clean, img) != nil {
		return blocked
	}
	return evidenceResult{Kind: "image", PNG: base64.StdEncoding.EncodeToString(clean.data.Bytes())}
}
