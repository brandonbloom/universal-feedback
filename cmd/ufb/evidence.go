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

func olderFile(a legacy.Artifact) queueFile {
	return queueFile{mediaType: a.MediaType, size: a.Size, reviewed: reviewedProfile(a)}
}

func reviewedProfile(a legacy.Artifact) bool {
	return a.Source == "" && (a.Profile == "file" ||
		(a.Profile == "screenshot" && (a.MediaType == "image/png" || a.MediaType == "image/jpeg")))
}

// evidenceMedia gives the types of files worth a preview, by extension.
var evidenceMedia = map[string]string{
	".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
	".gif": "image/gif", ".webp": "image/webp", ".heic": "image/heic",
	".txt": "text/plain", ".log": "text/plain", ".md": "text/markdown", ".csv": "text/csv", ".json": "application/json",
	".mp4": "video/mp4", ".mov": "video/quicktime", ".webm": "video/webm",
	".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".wav": "audio/wav",
}

func evidenceKind(a queueFile) string {
	// A type alone cannot authorize previews of a diagnostic collector.
	if !a.reviewed {
		return "unsupported"
	}
	switch {
	case a.mediaType == "image/png" || a.mediaType == "image/jpeg":
		if a.size <= 16<<20 {
			return "image"
		}
	case strings.HasPrefix(a.mediaType, "text/") || a.mediaType == "application/json" || strings.HasSuffix(a.mediaType, "+json"):
		if a.size <= 128<<10 {
			return "text"
		}
	}
	return "unsupported"
}

// Processed decisions hide items from polling, but never establish trust.
// Explain withheld previews without exposing names, custom identifiers or file contents.
func previewReason(a queueFile) string {
	switch {
	case !a.reviewed:
		return "unreviewed collector"
	case strings.HasPrefix(a.mediaType, "audio/"):
		return "audio"
	case strings.HasPrefix(a.mediaType, "video/"):
		return "video"
	case strings.HasPrefix(a.mediaType, "image/"):
		return "unsupported image format or size"
	default:
		return "unsupported type or size"
	}
}

// Recheck the local proof against the receiver's immutable report each time.
func (q feedbackQueue) trustedEvidence(ctx context.Context, in evidenceInput) (queueReport, bool) {
	id, err := uuid.Parse(in.ID)
	if err != nil || id.String() != in.ID {
		return queueReport{}, false
	}
	r, err := q.find(ctx, id)
	if err != nil {
		return queueReport{}, false
	}
	item, err := q.classify(r)
	return r, err == nil && item.Revision == in.Revision && (item.Status == "approved" || item.Status == "needs_review")
}

func (q feedbackQueue) readEvidence(ctx context.Context, _ *mcp.CallToolRequest, in evidenceInput) (*mcp.CallToolResult, evidenceResult, error) {
	r, ok := q.trustedEvidence(ctx, in)
	denied := withheld("trusted complete revision required")
	if !ok {
		return nil, denied, nil
	}
	files := r.files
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
		return nil, scrubEvidenceText([]byte(r.message)), nil
	case in.Index < 1 || in.Index > len(files):
		return nil, withheld("invalid index"), nil
	}
	a := files[in.Index-1]
	kind := evidenceKind(a)
	if kind == "unsupported" {
		return nil, withheld(previewReason(a)), nil
	}
	raw, ok := a.read(ctx)
	if !ok {
		return nil, withheld("attachment verification failed"), nil
	}
	var result evidenceResult
	if kind == "image" {
		result = scrubEvidenceImage(ctx, a.mediaType, raw)
	} else {
		result = scrubEvidenceText(raw)
	}
	if _, ok := q.trustedEvidence(ctx, in); !ok {
		return nil, denied, nil
	}
	return nil, result, nil
}

func (q feedbackQueue) evidenceBytes(ctx context.Context, id uuid.UUID, a legacy.Artifact) ([]byte, bool) {
	data, err := q.get(ctx, q.origin+"/ufb/submissions/"+id.String()+"/"+a.Path())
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
