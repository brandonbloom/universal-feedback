package legacy

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"strconv"
	"sync/atomic"
	"unicode/utf8"

	"github.com/google/uuid"
	"go.yaml.in/yaml/v3"
)

// Draft holds an editable inventory and its local bytes. Use NewDraft to start.
type Draft struct {
	Manifest Manifest
	Parts    map[uuid.UUID][]byte
}

// NewDraft assigns a fresh retry key. A message may be omitted for file-only reports.
func NewDraft(message string) *Draft {
	return &Draft{
		Manifest: Manifest{Version: Version, ID: uuid.New(), Message: message, Artifacts: []Artifact{}},
		Parts:    make(map[uuid.UUID][]byte),
	}
}

func checksum(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// Attach adds a file and takes ownership of data.
func (d *Draft) Attach(name string, mediaType string, profile string, data []byte) error {
	a := Artifact{
		ID:        uuid.New(),
		Name:      name,
		MediaType: mediaType,
		Profile:   profile,
		Size:      int64(len(data)),
		SHA256:    checksum(data),
	}
	m := d.Manifest
	m.Artifacts = append(m.Artifacts, a)
	if err := m.Validate(); err != nil {
		return err
	}
	d.Manifest = m
	d.Parts[a.ID] = data
	return nil
}

// EncodeManifest encodes the shallow YAML inventory of an offline bundle.
func EncodeManifest(m Manifest) ([]byte, error) {
	if err := m.Validate(); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	field := func(key string, value string) {
		if value == "" {
			return
		}
		data, _ := json.Marshal(value)
		data = bytes.ReplaceAll(data, []byte("\u0085"), []byte(`\u0085`))
		fmt.Fprintf(&buf, "%s: %s\n", key, data)
	}
	field("$schema", ManifestSchema)
	field("id", m.ID.String())
	field("message", m.Message)
	field("subject", m.Subject)
	field("subjectSource", m.SubjectSource)
	field("reportingApp", m.ReportingApp)
	field("reportingAppVersion", m.ReportingAppVersion)
	field("app", m.App)
	field("component", m.Component)
	field("traceId", m.TraceID)
	if len(m.Artifacts) == 0 {
		buf.WriteString("artifacts: []\n")
	} else {
		buf.WriteString("artifacts:\n")
		for _, a := range m.Artifacts {
			field("  - id", a.ID.String())
			field("    name", a.Name)
			field("    mediaType", a.MediaType)
			fmt.Fprintf(&buf, "    size: %d\n", a.Size)
			field("    sha256", a.SHA256)
			field("    profile", a.Profile)
			field("    source", a.Source)
		}
	}
	if buf.Len() > MaxManifest {
		return nil, errors.New("manifest too large")
	}
	return buf.Bytes(), nil
}

func parseYAML(data []byte) (Manifest, error) {
	return parseYAMLWithBody(data, nil)
}

func parseYAMLWithBody(data []byte, body *string) (Manifest, error) {
	if len(data) > MaxManifest || !utf8.Valid(data) || bytes.IndexByte(data, 0) >= 0 {
		return Manifest{}, errors.New("invalid YAML encoding or size")
	}
	dec := yaml.NewDecoder(bytes.NewReader(data))
	var doc yaml.Node
	if err := dec.Decode(&doc); err != nil {
		return Manifest{}, err
	}
	if dec.Decode(new(yaml.Node)) != io.EOF {
		return Manifest{}, errors.New("expected one YAML document")
	}
	var check func(*yaml.Node, int) error
	check = func(n *yaml.Node, depth int) error {
		if depth > 5 || n.Anchor != "" || n.Kind == yaml.AliasNode || n.Style&yaml.TaggedStyle != 0 || n.Tag == "!!merge" {
			return errors.New("unsupported YAML feature")
		}
		switch n.Kind {
		case yaml.MappingNode:
			// Bound mapping width before yaml.Decode checks duplicates pairwise.
			limit := 7 // artifact
			if depth == 1 {
				limit = 11 // manifest
			}
			if len(n.Content) > 2*limit {
				return errors.New("too many manifest fields")
			}
			seen := map[string]bool{}
			for i := 0; i < len(n.Content); i += 2 {
				k := n.Content[i]
				if k.Kind != yaml.ScalarNode || k.Tag != "!!str" || seen[k.Value] {
					return errors.New("invalid or duplicate YAML key")
				}
				seen[k.Value] = true
			}
		case yaml.SequenceNode:
			if len(n.Content) > MaxFiles {
				return errors.New("too many YAML items")
			}
		case yaml.ScalarNode:
			if n.Tag == "!!int" {
				size, err := strconv.ParseInt(n.Value, 10, 64)
				if err != nil || size <= 0 || strconv.FormatInt(size, 10) != n.Value {
					return errors.New("expected positive decimal size")
				}
			} else if n.Tag != "!!str" && !(n.Tag == "!!null" && n.Value == "null") {
				return errors.New("quote ambiguous YAML strings")
			}
		case yaml.DocumentNode:
		default:
			return errors.New("unsupported YAML node")
		}
		for _, child := range n.Content {
			if err := check(child, depth+1); err != nil {
				return err
			}
		}
		return nil
	}
	if err := check(&doc, 0); err != nil {
		return Manifest{}, err
	}
	var obj map[string]any
	if err := doc.Decode(&obj); err != nil {
		return Manifest{}, err
	}
	if body != nil {
		if obj == nil {
			return Manifest{}, errors.New("expected YAML front matter mapping")
		}
		if schema, exists := obj["$schema"]; exists {
			if schema != FeedbackSchema {
				return Manifest{}, errors.New("invalid Markdown schema")
			}
			obj["$schema"] = ManifestSchema
		}
		if _, exists := obj["message"]; exists {
			return Manifest{}, errors.New("message belongs in the Markdown body")
		}
		if *body != "" {
			obj["message"] = *body
		}
	}
	raw, err := json.Marshal(obj)
	if err != nil {
		return Manifest{}, err
	}
	return ParseManifest(raw)
}

// WriteToZIP writes a complete stored archive. It never closes w.
func (d *Draft) WriteToZIP(w io.Writer) error {
	data, err := EncodeManifest(d.Manifest)
	if err != nil {
		return err
	}
	const name = manifestName
	z := zip.NewWriter(w)
	put := func(path string, b []byte) error {
		entry, err := z.CreateHeader(&zip.FileHeader{Name: path, Method: zip.Store})
		if err != nil {
			return err
		}
		_, err = entry.Write(b)
		return err
	}
	if err = put(name, data); err != nil {
		return err
	}
	for _, a := range d.Manifest.Artifacts {
		b := d.Parts[a.ID]
		if int64(len(b)) != a.Size || checksum(b) != a.SHA256 {
			return errors.New("evidence changed")
		}
		if err = put(a.Path(), b); err != nil {
			return err
		}
	}
	return z.Close()
}

// Bundle is a verified read-only filesystem. Close it after use.
type Bundle struct {
	archive  *zip.Reader
	file     *os.File
	closed   atomic.Bool
	manifest Manifest
}

// Manifest returns an independent copy of the inventory.
func (b *Bundle) Manifest() Manifest {
	m := b.manifest
	m.Artifacts = append([]Artifact{}, m.Artifacts...)
	return m
}

func (b *Bundle) isClosed() bool {
	return b == nil || b.archive == nil || b.closed.Load()
}

// Open implements fs.FS without extracting files.
func (b *Bundle) Open(name string) (fs.File, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrInvalid}
	}
	if b.isClosed() {
		return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrClosed}
	}
	return b.archive.Open(name)
}

// Close releases the underlying archive.
func (b *Bundle) Close() error {
	if b.closed.Swap(true) || b.file == nil {
		return nil
	}
	return b.file.Close()
}

// OpenBundle verifies a stored ZIP or snapshots and verifies an unpacked directory.
func OpenBundle(path string) (result *Bundle, err error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, err
	}
	if info.IsDir() {
		return openDirectory(path)
	}
	if !info.Mode().IsRegular() {
		return nil, errors.New("expected regular archive")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	b := &Bundle{file: file}
	defer func() {
		if err != nil {
			err = errors.Join(err, b.Close())
		}
	}()
	info, err = file.Stat()
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() || info.Size() > MaxBytes+262144 {
		return nil, errors.New("invalid archive size or type")
	}
	return readArchive(b, file, info.Size())
}

func readArchive(b *Bundle, src io.ReaderAt, size int64) (*Bundle, error) {
	z, err := zip.NewReader(src, size)
	if err != nil {
		return nil, err
	}
	b.archive = z
	if len(z.File) > MaxFiles+1 {
		return nil, errors.New("too many entries")
	}
	entries := map[string]*zip.File{}
	for _, f := range z.File {
		if !fs.ValidPath(f.Name) || f.Method != zip.Store || f.Flags&1 != 0 || !f.Mode().IsRegular() || entries[f.Name] != nil || f.CompressedSize64 != f.UncompressedSize64 {
			return nil, errors.New("invalid ZIP entry")
		}
		entries[f.Name] = f
	}
	const name = manifestName
	if entries[name] == nil || entries[name].UncompressedSize64 > MaxManifest {
		return nil, errors.New("missing or oversized manifest")
	}
	raw, err := fs.ReadFile(z, name)
	if err != nil {
		return nil, err
	}
	b.manifest, err = parseYAML(raw)
	if err != nil {
		return nil, err
	}
	if len(entries) != 1+len(b.manifest.Artifacts) {
		return nil, errors.New("unexpected entry count")
	}
	for _, a := range b.manifest.Artifacts {
		f := entries[a.Path()]
		if f == nil || f.UncompressedSize64 != uint64(a.Size) {
			return nil, errors.New("missing or mis-sized payload")
		}
		r, err := f.Open()
		if err != nil {
			return nil, err
		}
		h := sha256.New()
		_, err = io.Copy(h, r)
		if err = errors.Join(err, r.Close()); err != nil {
			return nil, err
		}
		if hex.EncodeToString(h.Sum(nil)) != a.SHA256 {
			return nil, fmt.Errorf("bad digest for %s", a.ID)
		}
	}
	return b, nil
}
