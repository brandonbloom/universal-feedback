package ufb

import (
	"archive/zip"
	"bytes"
	"io/fs"
	"os"
	"path/filepath"
	"testing"
	"testing/fstest"
)

func TestArchive(t *testing.T) {
	for _, yaml := range []bool{false, true} {
		d := NewDraft("yes")
		if err := d.Attach("🌲.log", "text/plain", "example.org/log/v1", []byte("payload")); err != nil {
			t.Fatal(err)
		}
		var buf bytes.Buffer
		if err := d.WriteToZIP(&buf, yaml); err != nil {
			t.Fatal(err)
		}
		path := filepath.Join(t.TempDir(), "sample.ufb")
		if err := os.WriteFile(path, buf.Bytes(), 0600); err != nil {
			t.Fatal(err)
		}
		b, err := OpenBundle(path)
		if err != nil {
			t.Fatal(err)
		}
		if b.Manifest().Message != "yes" {
			t.Fatal("message changed")
		}
		member := d.Manifest.Artifacts[0].Path()
		if err := fstest.TestFS(b, member); err != nil {
			t.Fatal(err)
		}
		if data, err := fs.ReadFile(b, member); err != nil || string(data) != "payload" {
			t.Fatal(err)
		}
		b.Close()
	}
}

func TestRejectAmbiguity(t *testing.T) {
	for _, raw := range []string{
		"message: yes\nmessage: no",
		"message: &a example\napp: *a",
		"message: test\n---\napp: other",
		"message: !!str test",
	} {
		if _, err := parseYAML([]byte("ufb: 2026.12.20\nid: eadfdbd3-230e-42b1-a535-d5097c98558c\n" + raw)); err == nil {
			t.Fatal(raw)
		}
	}
	for _, extra := range []string{`"message":"b"`, `"App":"other"`, `"artifacts":null`, `"app":""`} {
		if _, err := ParseManifest([]byte(`{"ufb":"2026.12.20","id":"eadfdbd3-230e-42b1-a535-d5097c98558c","message":"a",` + extra + "}")); err == nil {
			t.Fatal(extra)
		}
	}
}

func TestRejectExtraFiles(t *testing.T) {
	for _, name := range []string{"../escape", "manifest.json", "manifest.yaml", "extra"} {
		f, err := os.CreateTemp(t.TempDir(), "bundle")
		if err != nil {
			t.Fatal(err)
		}
		z := zip.NewWriter(f)
		raw, _ := EncodeManifest(NewDraft("hi").Manifest, false)
		for _, entry := range []string{"manifest.json", name} {
			w, err := z.CreateHeader(&zip.FileHeader{Name: entry})
			if err != nil {
				t.Fatal(err)
			}
			if _, err = w.Write(raw); err != nil {
				t.Fatal(err)
			}
		}
		if err := z.Close(); err != nil {
			t.Fatal(err)
		}
		f.Close()
		if b, err := OpenBundle(f.Name()); err == nil {
			b.Close()
			t.Fatal(name)
		}
	}
}

func TestScreening(t *testing.T) {
	var review Screening
	review.ScanFile(Artifact{MediaType: "application/json"}, []byte(`{"token":"synthetic"}`))
	review.ScanFile(Artifact{MediaType: "image/png"}, []byte("unchecked"))
	review.ScanFile(Artifact{MediaType: "text/plain"}, []byte{0xff})
	if len(review.Flags) != 1 || review.Flags[0] != "credential" || review.Unchecked != 2 {
		t.Fatal(review)
	}
}

func TestLayers(t *testing.T) {
	open := func(d *Draft, yaml bool) *Bundle {
		t.Helper()
		f, err := os.CreateTemp(t.TempDir(), "layer")
		if err != nil {
			t.Fatal(err)
		}
		if err = d.WriteToZIP(f, yaml); err != nil {
			t.Fatal(err)
		}
		f.Close()
		b, err := OpenBundle(f.Name())
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { b.Close() })
		return b
	}
	first := NewDraft("base")
	second := NewDraft("addendum")
	for _, d := range []*Draft{first, second} {
		if err := d.Attach("log.txt", "text/plain", "file", []byte(d.Manifest.Message)); err != nil {
			t.Fatal(err)
		}
	}
	a := open(first, false)
	b := open(second, true)
	view, err := Layers(a, b)
	if err != nil {
		t.Fatal(err)
	}
	paths := []string{
		"layers/0001-" + a.Manifest().ID.String() + "/manifest.json",
		"layers/0002-" + b.Manifest().ID.String() + "/manifest.yaml",
		a.Manifest().Artifacts[0].Path(),
		b.Manifest().Artifacts[0].Path(),
	}
	if err = fstest.TestFS(view, paths...); err != nil {
		t.Fatal(err)
	}
	for i, want := range []string{"base", "addendum"} {
		data, err := fs.ReadFile(view, paths[i+2])
		if err != nil || string(data) != want {
			t.Fatal(string(data), err)
		}
	}
	if _, err := Layers(a, a); err == nil {
		t.Fatal("duplicate layer accepted")
	}
	second.Manifest.Artifacts = first.Manifest.Artifacts
	second.Parts = first.Parts
	if _, err := Layers(a, open(second, false)); err == nil {
		t.Fatal("shadowed evidence")
	}
}
