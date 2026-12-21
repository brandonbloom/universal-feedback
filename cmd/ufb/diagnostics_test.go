package main

import (
	"bytes"
	"encoding/json"
	"io/fs"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
)

func TestDiagnosticSelection(t *testing.T) {
	for _, tc := range []struct {
		flags []string
		keys  []string
	}{
		{},
		{[]string{"-cpu"}, []string{"logicalCPUs"}},
		{[]string{"-system"}, []string{"os", "arch"}},
		{[]string{"-runtime", "-cpu"}, []string{"logicalCPUs", "goVersion", "gomaxprocs"}},
	} {
		path := filepath.Join(t.TempDir(), "test.ufb")
		if err := pack(append(tc.flags, "-message", "test", path)); err != nil {
			t.Fatal(err)
		}
		b, err := ufb.OpenBundle(path)
		if err != nil {
			t.Fatal(err)
		}
		defer b.Close()
		files := b.Manifest().Artifacts
		if len(tc.keys) == 0 {
			if len(files) != 0 {
				t.Fatal(files)
			}
			continue
		}
		if len(files) != 1 || files[0].Profile != "system" {
			t.Fatal(files)
		}
		raw, err := fs.ReadFile(b, files[0].Path())
		if err != nil {
			t.Fatal(err)
		}
		var fields map[string]any
		if err := json.Unmarshal(raw, &fields); err != nil {
			t.Fatal(err)
		}
		if len(fields) != len(tc.keys) {
			t.Fatal(fields)
		}
		for _, k := range tc.keys {
			if fields[k] == nil {
				t.Fatal(k, fields)
			}
		}
	}
}

func TestDumpReview(t *testing.T) {
	dir := t.TempDir()
	stacks := filepath.Join(dir, "private.bin")
	memory := filepath.Join(dir, "private.txt")
	path := filepath.Join(dir, "test.ufb")
	text := []byte("goroutine 1 [running]:\r\n例 token=example\r\n")
	binary := []byte("hidden@example.org\x00\xff")
	for name, data := range map[string][]byte{stacks: text, memory: binary} {
		if err := os.WriteFile(name, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	args := []string{"-go-goroutines", stacks, "-go-core", memory, path}
	if err := pack(args); err == nil || !strings.Contains(err.Error(), "-reviewed-dumps") {
		t.Fatal(err)
	}
	if err := pack(append([]string{"-reviewed-dumps"}, args...)); err != nil {
		t.Fatal(err)
	}
	b, err := ufb.OpenBundle(path)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	files := b.Manifest().Artifacts
	if len(files) != 2 || files[0].Profile != "go-goroutines" || files[0].MediaType != "text/plain" || files[0].Name != "goroutines.txt" ||
		files[1].Profile != "go-core" || files[1].MediaType != "application/octet-stream" || files[1].Name != "core.bin" {
		t.Fatal(files)
	}
	for i, want := range [][]byte{text, binary} {
		got, err := fs.ReadFile(b, files[i].Path())
		if err != nil || !bytes.Equal(got, want) {
			t.Fatal(i, err)
		}
	}
	review, err := screen(b)
	if err != nil || !slices.Equal(review.Flags, []string{"credential"}) || review.Unchecked != 1 ||
		!slices.Equal(review.UncheckedPaths, []string{files[1].Path()}) || !slices.Equal(review.Dumps, []string{files[0].Path(), files[1].Path()}) {
		t.Fatal(review, err)
	}
	if err := scrub([]string{"-pattern", "example", path, path + ".out"}); err == nil {
		t.Fatal("scrub accepted core")
	}

	inbox, err := receiver.Open(filepath.Join(dir, "inbox.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer inbox.Close()
	server := httptest.NewServer(inbox)
	defer server.Close()
	t.Setenv("UFB_URL", server.URL)
	client := ufb.Client{Origin: server.URL}
	if err := run([]string{"send", path}); err == nil || !strings.Contains(err.Error(), "-reviewed-dumps") {
		t.Fatal(err)
	}
	if items, err := client.History(t.Context()); err != nil || len(items) != 0 {
		t.Fatal(items, err)
	}
	for range 2 {
		if err := run([]string{"send", "-reviewed-dumps", path}); err != nil {
			t.Fatal(err)
		}
	}
	report, err := client.Read(t.Context(), b.Manifest().ID)
	if err != nil || len(report.Transfers) != 2 || !report.Transfers[0].Complete || !report.Transfers[1].Complete {
		t.Fatal(report, err)
	}
}

func TestInvalidDump(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "test")
	for _, data := range []string{"", "bad\xff", "bad\x00"} {
		if err := os.WriteFile(path, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		if err := pack([]string{"-reviewed-dumps", "-go-goroutines", path, path + ".ufb"}); err == nil {
			t.Fatal("accepted invalid dump")
		}
		if _, err := os.Stat(path + ".ufb"); !os.IsNotExist(err) {
			t.Fatal("unexpected output", err)
		}
	}
	if _, err := (attachment{Path: path}).read(3); err == nil {
		t.Fatal("ignored remaining budget")
	}
}
