// Package sink implements the draft sink spec in drafts/spec/sink.md. It takes
// feedback reports and offers no way to read them back over the network.
package sink

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	"go.yaml.in/yaml/v3"
	"golang.org/x/text/cases"
	"golang.org/x/text/unicode/norm"
)

const markdownName = "feedback.md"

// maxEntries bounds the bookkeeping a small ZIP can cause.
const maxEntries = 10_000

// Report is a valid report. Front matter values are text, lists or maps of text.
type Report struct {
	Fields   map[string]any
	Message  string
	Markdown []byte
	// Later holds the files the sender will upload after the report.
	Later []File
	// entries are the other files in the bundle, by path.
	entries map[string]*zip.File
}

// File describes one file from the front matter's files list.
type File struct {
	Path   string
	Size   int64 // -1 when the report doesn't say.
	SHA256 string
	Later  bool
}

// ErrInvalid marks a report that breaks the spec. ErrTooLarge marks one that is
// bigger than this sink accepts.
var (
	ErrInvalid  = errors.New("invalid report")
	ErrTooLarge = errors.New("report is too large")
)

func invalid(format string, args ...any) error {
	return fmt.Errorf("%w: %s", ErrInvalid, fmt.Sprintf(format, args...))
}

var (
	idPattern     = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	digestPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)
	sizePattern   = regexp.MustCompile(`^(0|[1-9][0-9]*)$`)
	typePattern   = regexp.MustCompile(`^[^\s/]+/[^\s/]+$`)
)

// ParseMarkdown reads a report that is a single Markdown file.
func ParseMarkdown(data []byte) (*Report, error) {
	r, err := parseMarkdown(data)
	if err != nil {
		return nil, err
	}
	return r, r.check(nil)
}

// ParseBundle reads a report from a ZIP. The source must stay open while the
// report is in use. limit bounds the unpacked size.
func ParseBundle(source io.ReaderAt, size, limit int64) (*Report, error) {
	archive, err := zip.NewReader(source, size)
	if err != nil {
		return nil, invalid("not a readable ZIP file")
	}
	entries, err := listEntries(archive)
	if err != nil {
		return nil, err
	}
	head := entries[markdownName]
	if head == nil {
		return nil, invalid("%s is missing", markdownName)
	}
	delete(entries, markdownName)
	var data bytes.Buffer
	n, err := copyEntry(&data, head, limit)
	if err != nil {
		return nil, err
	}
	r, err := parseMarkdown(data.Bytes())
	if err != nil {
		return nil, err
	}
	r.entries = entries
	return r, r.check(func(want map[string]File) error {
		room := limit - n
		for path, entry := range entries {
			sum := sha256.New()
			n, err := copyEntry(sum, entry, room)
			if err != nil {
				return err
			}
			room -= n
			if f, ok := want[path]; ok {
				if f.Size >= 0 && f.Size != n {
					return invalid("%q has the wrong size", path)
				}
				if f.SHA256 != "" && f.SHA256 != hex.EncodeToString(sum.Sum(nil)) {
					return invalid("%q has the wrong contents", path)
				}
			}
		}
		return nil
	})
}

func listEntries(archive *zip.Reader) (map[string]*zip.File, error) {
	if len(archive.File) > maxEntries {
		return nil, ErrTooLarge
	}
	entries := map[string]*zip.File{}
	tops := map[string]bool{}
	for _, f := range archive.File {
		// Clutter that ordinary tools add when someone zips a folder by hand.
		if strings.HasSuffix(f.Name, "/") || strings.HasPrefix(f.Name, "__MACOSX/") || f.Name[strings.LastIndex(f.Name, "/")+1:] == ".DS_Store" {
			continue
		}
		if f.Flags&1 != 0 || f.Method != zip.Store && f.Method != zip.Deflate {
			return nil, invalid("%q is encrypted or uses an unsupported compression method", f.Name)
		}
		if entries[f.Name] != nil {
			return nil, invalid("%q appears twice", f.Name)
		}
		entries[f.Name] = f
		top, _, _ := strings.Cut(f.Name, "/")
		tops[top] = true
	}
	if entries[markdownName] == nil && len(tops) == 1 {
		inner := map[string]*zip.File{}
		for name, f := range entries {
			_, rest, _ := strings.Cut(name, "/")
			inner[rest] = f
		}
		return inner, nil
	}
	return entries, nil
}

// copyEntry unpacks one entry, trusting neither its declared size nor checksum.
func copyEntry(w io.Writer, f *zip.File, limit int64) (int64, error) {
	r, err := f.Open()
	if err != nil {
		return 0, invalid("%q can't be read", f.Name)
	}
	defer r.Close()
	n, err := io.Copy(w, io.LimitReader(r, limit+1))
	if n > limit {
		return n, ErrTooLarge
	}
	if err != nil {
		return n, invalid("%q can't be read", f.Name)
	}
	return n, nil
}

func parseMarkdown(data []byte) (*Report, error) {
	if !utf8.Valid(data) {
		return nil, invalid("%s is not UTF-8", markdownName)
	}
	r := &Report{Markdown: data, Fields: map[string]any{}}
	text := strings.TrimPrefix(string(data), "\ufeff")
	first, rest, _ := strings.Cut(text, "\n")
	if strings.TrimSuffix(first, "\r") != "---" {
		r.Message = text
		return r, nil
	}
	var head strings.Builder
	for {
		line, after, more := strings.Cut(rest, "\n")
		if strings.TrimSuffix(line, "\r") == "---" {
			r.Message = after
			break
		}
		if !more {
			return nil, invalid("the details have no closing ---")
		}
		head.WriteString(line + "\n")
		rest = after
	}
	var err error
	if r.Fields, err = parseFields(head.String()); err != nil {
		return nil, err
	}
	if id, ok := r.Fields["id"]; ok {
		if s, _ := id.(string); !idPattern.MatchString(s) {
			return nil, invalid("id must be a lowercase UUID")
		}
	}
	return r, nil
}

func parseFields(head string) (map[string]any, error) {
	decoder := yaml.NewDecoder(strings.NewReader(head))
	var doc, extra yaml.Node
	if err := decoder.Decode(&doc); errors.Is(err, io.EOF) {
		return map[string]any{}, nil
	} else if err != nil {
		return nil, invalid("the details aren't valid YAML")
	}
	if err := decoder.Decode(&extra); !errors.Is(err, io.EOF) {
		return nil, invalid("the details hold more than one YAML document")
	}
	value, err := plain(doc.Content[0])
	if err != nil {
		return nil, err
	}
	if fields, ok := value.(map[string]any); ok {
		return fields, nil
	}
	if value == "" { // Only comments.
		return map[string]any{}, nil
	}
	return nil, invalid("the details aren't a list of fields")
}

// plain applies YAML's failsafe schema: every scalar is the text as written.
// Empty fields are dropped.
func plain(n *yaml.Node) (any, error) {
	if n.Kind == yaml.AliasNode || n.Anchor != "" || n.Style&yaml.TaggedStyle != 0 {
		return nil, invalid("the details use a YAML anchor, alias or tag")
	}
	switch n.Kind {
	case yaml.ScalarNode:
		return n.Value, nil
	case yaml.SequenceNode:
		list := make([]any, 0, len(n.Content))
		for _, item := range n.Content {
			v, err := plain(item)
			if err != nil {
				return nil, err
			}
			list = append(list, v)
		}
		return list, nil
	case yaml.MappingNode:
		fields, seen := map[string]any{}, map[string]bool{}
		for i := 0; i < len(n.Content); i += 2 {
			k, err := plain(n.Content[i])
			if err != nil {
				return nil, err
			}
			key, ok := k.(string)
			if !ok || seen[key] {
				return nil, invalid("the details repeat a field or use an unsupported name")
			}
			seen[key] = true
			v, err := plain(n.Content[i+1])
			if err != nil {
				return nil, err
			}
			if v != "" {
				fields[key] = v
			}
		}
		return fields, nil
	}
	return nil, invalid("the details aren't valid YAML")
}

// check applies the rules that span the message, the files list and the files.
func (r *Report) check(contents func(map[string]File) error) error {
	listed, err := r.files()
	if err != nil {
		return err
	}
	want := map[string]File{}
	paths := []string{markdownName}
	for path := range r.entries {
		paths = append(paths, path)
	}
	for _, f := range listed {
		if _, ok := want[f.Path]; ok {
			return invalid("%q is listed twice", f.Path)
		}
		want[f.Path] = f
		if f.Later {
			r.Later = append(r.Later, f)
			paths = append(paths, f.Path)
		} else if r.entries[f.Path] == nil && f.Path != markdownName {
			return invalid("%q is listed but isn't in the report", f.Path)
		}
	}
	if err := checkPaths(paths); err != nil {
		return err
	}
	evidence := false
	for _, path := range paths {
		evidence = evidence || strings.HasPrefix(path, "attachments/") || strings.HasPrefix(path, "data/")
	}
	if !evidence && strings.TrimSpace(r.Message) == "" {
		return invalid("there is no message and no file")
	}
	if contents != nil {
		return contents(want)
	}
	return nil
}

func (r *Report) files() ([]File, error) {
	value, ok := r.Fields["files"]
	if !ok {
		return nil, nil
	}
	list, ok := value.([]any)
	if !ok {
		return nil, invalid("files must be a list")
	}
	var files []File
	for _, item := range list {
		entry, ok := item.(map[string]any)
		if !ok {
			return nil, invalid("each entry in files needs a path")
		}
		f := File{Size: -1}
		for _, key := range []string{"path", "type", "profile", "size", "sha256", "later"} {
			value, ok := entry[key]
			if !ok {
				continue
			}
			s, ok := value.(string)
			valid := ok
			switch key {
			case "path":
				f.Path = s
			case "type":
				valid = valid && typePattern.MatchString(s)
			case "profile":
				valid = valid && strings.TrimSpace(s) != "" && !strings.ContainsAny(s, "\r\n")
			case "size":
				n, err := strconv.ParseInt(s, 10, 64)
				valid = valid && sizePattern.MatchString(s) && err == nil
				f.Size = n
			case "sha256":
				valid = valid && digestPattern.MatchString(s)
				f.SHA256 = s
			case "later":
				valid = s == "true"
				f.Later = true
			}
			if !valid {
				return nil, invalid("files has an unusable %s", key)
			}
		}
		if f.Path == "" {
			return nil, invalid("each entry in files needs a path")
		}
		if f.Later && (f.Size < 0 || f.SHA256 == "") {
			return nil, invalid("%q needs a size and sha256 to arrive later", f.Path)
		}
		files = append(files, f)
	}
	return files, nil
}

func checkPaths(paths []string) error {
	seen := map[string]bool{}
	folded := make([]string, len(paths))
	for i, path := range paths {
		parts := strings.Split(path, "/")
		for _, part := range parts {
			if part == "" || part == "." || part == ".." || len(part) > 255 {
				return invalid("%q is not a safe path", path)
			}
		}
		if !utf8.ValidString(path) || strings.ContainsFunc(path, func(c rune) bool { return c < 32 || c == 127 || c == '\\' }) {
			return invalid("%q is not a safe path", path)
		}
		if (parts[0] == "attachments" || parts[0] == "data") && len(parts) != 2 {
			return invalid("%q must be directly inside its folder", path)
		}
		folded[i] = cases.Fold().String(norm.NFC.String(path))
		if seen[folded[i]] {
			return invalid("%q matches another name", path)
		}
		seen[folded[i]] = true
	}
	for i, path := range folded {
		for at := strings.LastIndex(path, "/"); at > 0; at = strings.LastIndex(path[:at], "/") {
			if seen[path[:at]] {
				return invalid("%q uses a file as a folder", paths[i])
			}
		}
	}
	return nil
}
