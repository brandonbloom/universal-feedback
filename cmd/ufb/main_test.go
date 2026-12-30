package main

import (
	"os"
	"path/filepath"
	"slices"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func open(t *testing.T, path string) *ufb.Report {
	t.Helper()
	r, err := ufb.Open(path, ufb.MaxUnpacked)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { r.Close() })
	return r
}

func TestPackFinishedReport(t *testing.T) {
	dir := t.TempDir()
	source := "---\ncustom:\n  - a: 1\n---\nLook\n\n![Order](attachments/order.png)\n"
	if err := os.MkdirAll(filepath.Join(dir, "report/attachments"), 0o700); err != nil {
		t.Fatal(err)
	}
	for name, data := range map[string]string{"report/feedback.md": source, "report/attachments/order.png": "pixels"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	output := filepath.Join(dir, "out.ufb")
	if err := run([]string{"pack", "--from", filepath.Join(dir, "report"), output}); err != nil {
		t.Fatal(err)
	}
	r := open(t, output)
	if string(r.Markdown) != source || !slices.Equal(r.Paths(), []string{"attachments/order.png"}) {
		t.Error(string(r.Markdown), r.Paths())
	}
	if err := run([]string{"pack", "--message", "overwrite", output}); err == nil {
		t.Error("overwrote an existing file")
	}
	if err := run([]string{"pack", "--from", output, "--subject", "x", output + ".2"}); err == nil {
		t.Error("ignored a flag")
	}
}

func TestScrub(t *testing.T) {
	dir := t.TempDir()
	input, output := filepath.Join(dir, "in.ufb"), filepath.Join(dir, "out.ufb")
	log := filepath.Join(dir, "sam.log")
	if err := os.WriteFile(log, []byte("sam sample"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"pack", "--message", "sam", "--app", "sam", "--field", "team=x=y", input, log}); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"scrub", "--pattern", `\bsam\b`, input, output}); err != nil {
		t.Fatal(err)
	}
	original, result := open(t, input), open(t, output)
	if original.Field("app") != "sam" || original.Field("team") != "x=y" || result.Field("app") != "" || result.Field("team") != "" {
		t.Error(original.Fields, result.Fields)
	}
	if original.Field("id") == result.Field("id") || original.Message != "sam" || result.Message != "[removed]" {
		t.Error(original.Message, result.Message)
	}
	if data, _, err := result.Text("attachments/[removed].log"); err != nil || string(data) != "[removed] sample" {
		t.Error(string(data), err)
	}
}

func TestRefuseBinaryScrub(t *testing.T) {
	path := filepath.Join(t.TempDir(), "file.bin")
	if err := os.WriteFile(path, []byte{0, 1, 2}, 0o600); err != nil {
		t.Fatal(err)
	}
	input := path + ".ufb"
	if err := run([]string{"pack", input, path}); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"scrub", "--pattern", "word", input, input + ".out"}); err == nil {
		t.Error("accepted a binary file")
	}
	if _, err := os.Stat(input + ".out"); !os.IsNotExist(err) {
		t.Error("wrote output")
	}
}
