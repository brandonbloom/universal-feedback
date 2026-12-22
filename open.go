package ufb

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

// Open reads a report from a .ufb file, a Markdown file or an unpacked bundle.
// limit bounds its unpacked size. Close the report after use.
func Open(name string, limit int64) (*Report, error) {
	info, err := os.Stat(name)
	if err != nil {
		return nil, err
	}
	if info.IsDir() {
		return openFolder(name, limit)
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("%q isn't a file", name)
	}
	f, err := os.Open(name)
	if err != nil {
		return nil, err
	}
	if ext := strings.ToLower(filepath.Ext(name)); ext == ".md" || ext == ".markdown" {
		defer f.Close()
		data, err := io.ReadAll(io.LimitReader(f, limit+1))
		if err != nil {
			return nil, err
		}
		if int64(len(data)) > limit {
			return nil, ErrTooLarge
		}
		return ParseMarkdown(data)
	}
	r, err := ParseBundle(f, info.Size(), limit)
	if err != nil {
		return nil, errors.Join(err, f.Close())
	}
	r.close = f.Close
	return r, nil
}

// openFolder reads an unpacked bundle. Unlike a ZIP, a folder may hold unrelated
// private files, so anything the format doesn't name is an error.
func openFolder(name string, limit int64) (*Report, error) {
	root, err := os.OpenRoot(name)
	if err != nil {
		return nil, err
	}
	entries := map[string]opener{}
	err = fs.WalkDir(root.FS(), ".", func(path string, d fs.DirEntry, err error) error {
		if err != nil || path == "." || path == "attachments" || path == "data" || d.Name() == ".DS_Store" {
			return err
		}
		if !d.Type().IsRegular() || path != MarkdownName && !strings.HasPrefix(path, "attachments/") && !strings.HasPrefix(path, "data/") {
			return fmt.Errorf("the folder has an unexpected entry %q", path)
		}
		entries[path] = func() (io.ReadCloser, error) { return root.Open(path) }
		return nil
	})
	var r *Report
	if err == nil {
		r, err = assemble(entries, limit)
	}
	if err != nil {
		return nil, errors.Join(err, root.Close())
	}
	r.close = root.Close
	return r, nil
}
