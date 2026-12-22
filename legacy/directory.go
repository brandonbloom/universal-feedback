package legacy

import (
	"archive/zip"
	"bytes"
	"errors"
	"io"
	"os"
)

const manifestName = "feedback.yaml"

// A directory may change between verification and submission. Snapshot only
// declared regular files under a confined root, then use the normal ZIP checks.
func openDirectory(path string) (*Bundle, error) {
	root, err := os.OpenRoot(path)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	var buf, marker bytes.Buffer
	z := zip.NewWriter(&buf)
	copyEntry := func(name string, max int64) error {
		info, err := root.Lstat(name)
		if err != nil {
			return err
		}
		if !info.Mode().IsRegular() || info.Size() > max {
			return errors.New("unexpected bundle member type or size")
		}
		f, err := root.Open(name)
		if err != nil {
			return err
		}
		defer f.Close()
		dst, err := z.CreateHeader(&zip.FileHeader{Name: name, Method: zip.Store})
		if err != nil {
			return err
		}
		if name == manifestName {
			dst = io.MultiWriter(dst, &marker)
		}
		n, err := io.Copy(dst, io.LimitReader(f, max+1))
		if err != nil {
			return err
		}
		if n != info.Size() {
			return errors.New("bundle changed during inspection")
		}
		return nil
	}
	// Only the marker and the optional artifacts directory belong at the root.
	dir, err := root.Open(".")
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	names, err := dir.Readdirnames(3)
	if err != nil {
		return nil, err
	}
	for _, name := range names {
		if name != manifestName && name != "artifacts" {
			return nil, errors.New("unexpected file in bundle directory")
		}
	}
	if err := copyEntry(manifestName, MaxManifest); err != nil {
		return nil, err
	}
	manifest, err := parseYAML(marker.Bytes())
	if err != nil {
		return nil, err
	}
	expected := make(map[string]int64)
	for _, artifact := range manifest.Artifacts {
		expected[artifact.Path()] = int64(artifact.Size)
	}
	if len(names) == 2 {
		info, err := root.Lstat("artifacts")
		if err != nil || !info.IsDir() {
			return nil, errors.New("expected artifacts directory")
		}
		files, err := root.Open("artifacts")
		if err != nil {
			return nil, err
		}
		defer files.Close()
		members, err := files.Readdirnames(MaxFiles + 1)
		if (err != nil && err != io.EOF) || len(members) != len(expected) {
			return nil, errors.New("invalid artifact count")
		}
		for _, name := range members {
			path := "artifacts/" + name
			size, ok := expected[path]
			if !ok {
				return nil, errors.New("unexpected artifact path")
			}
			if err := copyEntry(path, size); err != nil {
				return nil, err
			}
		}
	}
	if err := z.Close(); err != nil {
		return nil, err
	}
	return readArchive(&Bundle{}, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
}
