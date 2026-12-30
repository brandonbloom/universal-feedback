package main

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/brandonbloom/universal-feedback/sink"
)

func TestDiagnosticSelection(t *testing.T) {
	for _, tc := range []struct {
		flags []string
		keys  []string
	}{
		{},
		{[]string{"--cpu"}, []string{"logicalCPUs"}},
		{[]string{"--system"}, []string{"os", "arch"}},
		{[]string{"--runtime", "--cpu"}, []string{"logicalCPUs", "goVersion", "gomaxprocs"}},
	} {
		path := filepath.Join(t.TempDir(), "test.ufb")
		if err := run(append(append([]string{"pack"}, tc.flags...), "--message", "test", path)); err != nil {
			t.Fatal(err)
		}
		r := open(t, path)
		if len(tc.keys) == 0 {
			if len(r.Paths()) != 0 {
				t.Fatal(r.Paths())
			}
			continue
		}
		raw, _, err := r.Text("data/system.json")
		if err != nil {
			t.Fatal(err)
		}
		var fields map[string]any
		if err := json.Unmarshal(raw, &fields); err != nil || len(fields) != len(tc.keys) {
			t.Fatal(fields, err)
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
	stacks, memory, path := filepath.Join(dir, "private.bin"), filepath.Join(dir, "private.txt"), filepath.Join(dir, "test.ufb")
	text, binary := "goroutine 1 [running]:\r\n例 token=example\r\n", "hidden@example.org\x00\xff"
	for name, data := range map[string]string{stacks: text, memory: binary} {
		if err := os.WriteFile(name, []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	args := []string{"--go-goroutines", stacks, "--go-core", memory, path}
	if err := run(append([]string{"pack"}, args...)); err == nil || !strings.Contains(err.Error(), "--reviewed-dumps") {
		t.Fatal(err)
	}
	if err := run(append([]string{"pack", "--reviewed-dumps"}, args...)); err != nil {
		t.Fatal(err)
	}
	r := open(t, path)
	dumps := []string{"data/go-core.bin", "data/go-goroutines.txt"}
	if !slices.Equal(r.Paths(), dumps) {
		t.Fatal(r.Paths())
	}
	if got, _, err := r.Text(dumps[1]); err != nil || string(got) != text {
		t.Fatal(string(got), err)
	}
	review, err := screen(r)
	if err != nil || !slices.Equal(review.Flags[dumps[1]], []string{"credential"}) ||
		!slices.Equal(review.Unchecked, dumps[:1]) || !slices.Equal(review.Dumps, dumps) {
		t.Fatal(review, err)
	}
	if err := run([]string{"scrub", "--pattern", "example", path, path + ".out"}); err == nil {
		t.Fatal("scrub accepted core")
	}

	store, err := sink.OpenStore(filepath.Join(dir, "feedback"))
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(&sink.Handler{Store: store, Tracker: true})
	defer server.Close()
	t.Setenv("UFB_URL", server.URL)
	if err := run([]string{"send", path}); err == nil || !strings.Contains(err.Error(), "--reviewed-dumps") {
		t.Fatal(err)
	}
	for range 2 {
		if err := run([]string{"send", "--reviewed-dumps", path}); err != nil {
			t.Fatal(err)
		}
	}
	address := server.URL + "/reports/" + r.Field("id")
	note := filepath.Join(dir, "note.md")
	if err := os.WriteFile(note, []byte("One more thing"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"reports"}, {"reply", address, note}, {"read", address}, {"remove", address}} {
		if err := run(args); err != nil {
			t.Fatal(args, err)
		}
	}
	if err := run([]string{"read", address}); err == nil {
		t.Fatal("read a removed report")
	}
}

func TestInvalidDump(t *testing.T) {
	path := filepath.Join(t.TempDir(), "test")
	for _, data := range []string{"", "bad\xff", "bad\x00"} {
		if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := run([]string{"pack", "--reviewed-dumps", "--go-goroutines", path, path + ".ufb"}); err == nil {
			t.Fatal("accepted invalid dump")
		}
		if _, err := os.Stat(path + ".ufb"); !os.IsNotExist(err) {
			t.Fatal("unexpected output", err)
		}
	}
	if _, err := readFile(path, 3); err == nil {
		t.Fatal("ignored remaining budget")
	}
}
