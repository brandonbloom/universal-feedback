package ufb

import (
	"archive/zip"
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"maps"
	"path"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"

	"golang.org/x/text/cases"
	"golang.org/x/text/unicode/norm"
)

// Draft is a report being written. It stays on this device until it is sent.
type Draft struct {
	// Message is Markdown. It can place an attachment between paragraphs with Place.
	Message string
	// Fields are the details above the message, such as subject, app and version.
	Fields map[string]string
	files  []draftFile
}

type draftFile struct {
	path string
	data []byte
}

// NewDraft starts a report with a new ID, so that sending it can be retried.
func NewDraft(message string) *Draft {
	return &Draft{Message: message, Fields: map[string]string{"ufb": Edition, "id": NewID()}}
}

// NewID returns a random lowercase UUID.
func NewID() string {
	var b [16]byte
	rand.Read(b[:])
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	h := hex.EncodeToString(b[:])
	return h[:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

// Attach adds a file the reporter chose and returns its path in the bundle. The
// name changes only where it has to, so show it to the reporter.
func (d *Draft) Attach(name string, data []byte) string {
	name = safeName(name)
	ext := path.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	for n := 2; d.taken("attachments/" + name); n++ {
		suffix := fmt.Sprintf(" (%d)", n)
		name = shorten(stem, 255-len(suffix)-len(ext)) + suffix + ext
	}
	d.files = append(d.files, draftFile{"attachments/" + name, data})
	return "attachments/" + name
}

// AddData adds a file that answers a named request, such as system.json.
func (d *Draft) AddData(name string, data []byte) error {
	if name != safeName(name) || d.taken("data/"+name) {
		return fmt.Errorf("%q can't be used as a data file name", name)
	}
	d.files = append(d.files, draftFile{"data/" + name, data})
	return nil
}

func (d *Draft) taken(path string) bool {
	return slices.ContainsFunc(d.files, func(f draftFile) bool { return fold(f.path) == fold(path) })
}

// Place returns the line that shows a file at that point in the message. Put an
// empty line before and after it.
func Place(path, label string) string {
	target := strings.NewReplacer("%", "%25", "#", "%23", "&", "%26").Replace(path)
	label = strings.NewReplacer(`\`, `\\`, "[", `\[`, "]", `\]`, "\r", " ", "\n", " ").Replace(label)
	line := "[" + label + "](<" + target + ">)"
	switch strings.ToLower(filepath.Ext(path)) {
	case ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".avif", ".svg":
		line = "!" + line
	}
	return line
}

// Markdown returns the draft's feedback.md.
func (d *Draft) Markdown() []byte {
	fields := map[string]any{}
	for name, value := range d.Fields {
		fields[name] = value
	}
	return encodeMarkdown(fields, d.Message)
}

// WriteTo writes the draft as a bundle.
func (d *Draft) WriteTo(w io.Writer) (int64, error) {
	r, err := d.Report()
	if err != nil {
		return 0, err
	}
	return r.WriteTo(w)
}

// Report checks the draft and returns it as a report that can be sent.
func (d *Draft) Report() (*Report, error) {
	entries := map[string]opener{MarkdownName: memory(d.Markdown())}
	size := int64(len(d.Markdown()))
	for _, f := range d.files {
		entries[f.path] = memory(f.data)
		size += int64(len(f.data))
	}
	return assemble(entries, size)
}

func memory(data []byte) opener {
	return func() (io.ReadCloser, error) { return io.NopCloser(bytes.NewReader(data)), nil }
}

// WriteTo writes the report as a bundle, with feedback.md first.
func (r *Report) WriteTo(w io.Writer) (int64, error) {
	count := &counter{w: w}
	archive := zip.NewWriter(count)
	write := func(name string, source io.Reader) error {
		entry, err := archive.CreateHeader(&zip.FileHeader{Name: name, Method: zip.Store})
		if err == nil {
			_, err = io.Copy(entry, source)
		}
		return err
	}
	if err := write(MarkdownName, bytes.NewReader(r.Markdown)); err != nil {
		return count.n, err
	}
	for _, path := range r.Paths() {
		source, err := r.Open(path)
		if err != nil {
			return count.n, err
		}
		if err := errors.Join(write(path, source), source.Close()); err != nil {
			return count.n, err
		}
	}
	return count.n, archive.Close()
}

type counter struct {
	w io.Writer
	n int64
}

func (c *counter) Write(p []byte) (int, error) {
	n, err := c.w.Write(p)
	c.n += int64(n)
	return n, err
}

// fieldOrder puts the fields people look for first. Others follow by name.
var fieldOrder = []string{"ufb", "id", "time", "subject", "app", "version", "url", "reply", "platform", "os", "browser", "device", "via"}

func encodeMarkdown(fields map[string]any, message string) []byte {
	var out bytes.Buffer
	out.WriteString("---\n")
	names := slices.SortedFunc(maps.Keys(fields), func(a, b string) int {
		rank := func(name string) int {
			if i := slices.Index(fieldOrder, name); i >= 0 {
				return i
			}
			if name == "files" {
				return len(fieldOrder) + 1
			}
			return len(fieldOrder)
		}
		if d := rank(a) - rank(b); d != 0 {
			return d
		}
		return strings.Compare(a, b)
	})
	for _, name := range names {
		encodeField(&out, "", name, fields[name])
	}
	out.WriteString("---\n")
	out.WriteString(message)
	return out.Bytes()
}

var plainName = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_-]*$`)

// encodeField writes one field as YAML. A list of maps gets a line per detail, so
// people can read it. Anything deeper goes on one line.
func encodeField(out *bytes.Buffer, prefix, name string, value any) {
	if value == "" {
		return
	}
	if !plainName.MatchString(name) {
		name = quote(name)
	}
	list, ok := value.([]any)
	if !ok || !slices.ContainsFunc(list, func(item any) bool { m, ok := item.(map[string]any); return ok && len(m) > 0 }) {
		fmt.Fprintf(out, "%s%s: %s\n", prefix, name, inline(value))
		return
	}
	fmt.Fprintf(out, "%s%s:\n", prefix, name)
	for _, item := range list {
		m, ok := item.(map[string]any)
		if !ok || len(m) == 0 {
			fmt.Fprintf(out, "%s  - %s\n", prefix, inline(item))
			continue
		}
		lead := prefix + "  - "
		for _, key := range slices.SortedFunc(maps.Keys(m), func(a, b string) int {
			if (a == "path") != (b == "path") {
				if a == "path" {
					return -1
				}
				return 1
			}
			return strings.Compare(a, b)
		}) {
			label := key
			if !plainName.MatchString(label) {
				label = quote(label)
			}
			fmt.Fprintf(out, "%s%s: %s\n", lead, label, inline(m[key]))
			lead = prefix + "    "
		}
	}
}

func inline(value any) string {
	switch v := value.(type) {
	case []any:
		parts := make([]string, len(v))
		for i, item := range v {
			parts[i] = inline(item)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	case map[string]any:
		var parts []string
		for _, key := range slices.Sorted(maps.Keys(v)) {
			parts = append(parts, quote(key)+": "+inline(v[key]))
		}
		return "{" + strings.Join(parts, ", ") + "}"
	default:
		return quote(fmt.Sprint(v))
	}
}

// quote writes a YAML double-quoted string on one line.
func quote(s string) string {
	var out strings.Builder
	out.WriteByte('"')
	for _, c := range strings.ToValidUTF8(s, "\uFFFD") {
		switch {
		case c == '"' || c == '\\':
			out.WriteByte('\\')
			out.WriteRune(c)
		case c == '\n':
			out.WriteString(`\n`)
		case c == '\t':
			out.WriteString(`\t`)
		case c < 0x20 || c >= 0x7f && c < 0xa0 || c == 0x2028 || c == 0x2029 || c == 0xfeff || c == 0xfffe || c == 0xffff:
			fmt.Fprintf(&out, `\u%04X`, c)
		default:
			out.WriteRune(c)
		}
	}
	out.WriteByte('"')
	return out.String()
}

var reservedName = regexp.MustCompile(`(?i)^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])(\.|$)`)

// safeName changes a file name so that every system can store it.
func safeName(name string) string {
	name = strings.Map(func(c rune) rune {
		if c < 32 || c >= 0x7f && c < 0xa0 || strings.ContainsRune(`/\<>:"|?*`, c) {
			return '-'
		}
		return c
	}, strings.ToValidUTF8(name, "-"))
	name = strings.TrimRight(strings.TrimLeft(name, "."), ". ")
	if name == "" {
		name = "file"
	}
	if reservedName.MatchString(name) {
		name = "_" + name
	}
	if ext := path.Ext(name); len(name) > 255 && len(ext) < 32 {
		return shorten(strings.TrimSuffix(name, ext), 255-len(ext)) + ext
	}
	return strings.TrimRight(shorten(name, 255), ". ")
}

// shorten cuts text to a number of bytes without splitting a character.
func shorten(s string, limit int) string {
	if len(s) <= limit {
		return s
	}
	for limit > 0 && !utf8.RuneStart(s[limit]) {
		limit--
	}
	return s[:limit]
}

func fold(path string) string { return cases.Fold().String(norm.NFC.String(path)) }
