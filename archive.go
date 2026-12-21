package ufb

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

// EncodeManifest returns JSON by default. YAML is experimental and archive-only.
func EncodeManifest(m Manifest, useYAML bool) ([]byte, error) {
	if err := m.Validate(); err != nil {
		return nil, err
	}
	if m.Artifacts == nil {
		m.Artifacts = []Artifact{}
	}
	data, err := json.MarshalIndent(m, "", "  ")
	if err != nil {
		return nil, err
	}
	if useYAML {
		var obj map[string]any
		if err = json.Unmarshal(data, &obj); err != nil {
			return nil, err
		}
		// JSON numbers otherwise become floats and may be emitted in scientific notation.
		for i, item := range obj["artifacts"].([]any) {
			item.(map[string]any)["size"] = m.Artifacts[i].Size
		}
		data, err = yaml.Marshal(obj)
	}
	if len(data) > MaxManifest {
		return nil, errors.New("manifest too large")
	}
	return data, err
}

func parseYAML(data []byte) (Manifest, error) {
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
		if n.Kind == yaml.ScalarNode && n.Tag != "!!str" && n.Tag != "!!int" && n.Tag != "!!null" {
			return errors.New("quote ambiguous YAML strings")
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
	raw, err := json.Marshal(obj)
	if err != nil {
		return Manifest{}, err
	}
	return ParseManifest(raw)
}

// WriteToZIP writes a complete stored archive. It never closes w.
func (d *Draft) WriteToZIP(w io.Writer, useYAML bool) error {
	data, err := EncodeManifest(d.Manifest, useYAML)
	if err != nil {
		return err
	}
	name := "manifest.json"
	if useYAML {
		name = "manifest.yaml"
	}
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
	archive  *zip.ReadCloser
	manifest Manifest
}

// Manifest returns an independent copy of the inventory.
func (b *Bundle) Manifest() Manifest {
	m := b.manifest
	m.Artifacts = append([]Artifact{}, m.Artifacts...)
	return m
}

// Open implements fs.FS without extracting files.
func (b *Bundle) Open(name string) (fs.File, error) {
	if b.archive == nil {
		return nil, fs.ErrClosed
	}
	return b.archive.Open(name)
}

// Close releases the underlying archive.
func (b *Bundle) Close() error {
	if b.archive == nil {
		return nil
	}
	err := b.archive.Close()
	b.archive = nil
	return err
}

// OpenBundle checks all entry paths, sizes and digests before exposing bytes.
func OpenBundle(path string) (result *Bundle, err error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() || info.Size() > MaxBytes+262144 {
		return nil, errors.New("invalid archive size or type")
	}
	z, err := zip.OpenReader(path)
	if err != nil {
		return nil, err
	}
	b := &Bundle{archive: z}
	defer func() {
		if err != nil {
			err = errors.Join(err, b.Close())
		}
	}()
	if len(z.File) > MaxFiles+1 {
		return nil, errors.New("too many entries")
	}
	entries := map[string]*zip.File{}
	for _, f := range z.File {
		if f.Method != zip.Store || f.Flags&1 != 0 || !f.Mode().IsRegular() || entries[f.Name] != nil || f.CompressedSize64 != f.UncompressedSize64 {
			return nil, errors.New("invalid ZIP entry")
		}
		entries[f.Name] = f
	}
	name := "manifest.json"
	if entries[name] == nil {
		name = "manifest.yaml"
	}
	if entries[name] == nil || entries[name].UncompressedSize64 > MaxManifest {
		return nil, errors.New("missing or oversized manifest")
	}
	raw, err := fs.ReadFile(z, name)
	if err != nil {
		return nil, err
	}
	if name == "manifest.yaml" {
		b.manifest, err = parseYAML(raw)
	} else {
		b.manifest, err = ParseManifest(raw)
	}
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
