package ufb

import (
	"archive/zip"
	"errors"
	"fmt"
	"io/fs"
	"strings"
)

// Layers returns an experimental read-only union of already verified bundles.
// The caller must keep every bundle open and authorize access to all of them.
// Manifest paths include a one-based layer number and the original report ID.
// Artifact paths remain stable. No file can shadow another layer's evidence.
func Layers(bundles ...*Bundle) (fs.FS, error) {
	if len(bundles) == 0 {
		return nil, errors.New("expected at least one bundle")
	}
	index := &zip.Reader{}
	seen := map[string]bool{}
	for i, b := range bundles {
		if b.isClosed() {
			return nil, fs.ErrClosed
		}
		id := b.manifest.ID.String()
		if seen[id] {
			return nil, fmt.Errorf("repeated layer %s", id)
		}
		seen[id] = true
		for _, file := range b.archive.File {
			// A copied ZIP entry retains its original backing reader and offset.
			// Only the virtual name changes, never the underlying payload.
			entry := *file
			if strings.HasPrefix(entry.Name, "manifest.") {
				entry.Name = fmt.Sprintf("layers/%04d-%s/%s", i+1, id, entry.Name)
			}
			if seen[entry.Name] {
				return nil, fmt.Errorf("conflicting path %s", entry.Name)
			}
			seen[entry.Name] = true
			index.File = append(index.File, &entry)
		}
	}
	return &layerView{
		sources: append([]*Bundle(nil), bundles...),
		index:   index,
	}, nil
}

type layerView struct {
	sources []*Bundle
	index   *zip.Reader
}

func (v *layerView) Open(name string) (fs.File, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrInvalid}
	}
	for _, b := range v.sources {
		if b.isClosed() {
			return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrClosed}
		}
	}
	return v.index.Open(name)
}
