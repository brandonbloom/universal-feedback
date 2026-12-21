package main

import (
	"bytes"
	"io/fs"
	"os"
	"path/filepath"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func TestScrub(t *testing.T) {
	dir := t.TempDir()
	input := filepath.Join(dir, "in.ufb")
	output := filepath.Join(dir, "out.ufb")
	log := filepath.Join(dir, "sam.log")
	if err := os.WriteFile(log, []byte("sam sample"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := pack([]string{"-message", "sam", "-app", "sam", "-reporting-app", "Desk", "-reporting-app-version", "2", input, log}); err != nil {
		t.Fatal(err)
	}
	if err := scrub([]string{"-pattern", `\bsam\b`, input, output}); err != nil {
		t.Fatal(err)
	}
	original, err := ufb.OpenBundle(input)
	if err != nil {
		t.Fatal(err)
	}
	defer original.Close()
	result, err := ufb.OpenBundle(output)
	if err != nil {
		t.Fatal(err)
	}
	defer result.Close()
	m := result.Manifest()
	if original.Manifest().ReportingApp != "Desk" || original.Manifest().ReportingAppVersion != "2" || m.ReportingApp != "" || m.ReportingAppVersion != "" {
		t.Fatal("expected reporting context only in original")
	}
	if original.Manifest().ID == m.ID || original.Manifest().Message != "sam" || m.Message != "[removed]" || m.App != "" || m.Artifacts[0].Name != "[removed].log" {
		t.Fatal(m)
	}
	raw, err := fs.ReadFile(result, m.Artifacts[0].Path())
	if err != nil || !bytes.Equal(raw, []byte("[removed] sample")) {
		t.Fatal(string(raw), err)
	}
	if err = pack([]string{"-message", "overwrite", output}); err == nil {
		t.Fatal("overwrote existing archive")
	}
}

func TestRefuseBinaryScrub(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "file.bin")
	if err := os.WriteFile(path, []byte{0, 1, 2}, 0600); err != nil {
		t.Fatal(err)
	}
	input := path + ".ufb"
	if err := pack([]string{input, path}); err != nil {
		t.Fatal(err)
	}
	if err := scrub([]string{"-pattern", "word", input, input + ".out"}); err == nil {
		t.Fatal("binary accepted")
	}
	if _, err := os.Stat(input + ".out"); !os.IsNotExist(err) {
		t.Fatal("wrote output")
	}
}
