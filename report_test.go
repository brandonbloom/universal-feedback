package ufb

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"reflect"
	"testing"
)

func bundle(t *testing.T, method uint16, entries [][2]string) []byte {
	t.Helper()
	var out bytes.Buffer
	z := zip.NewWriter(&out)
	for _, e := range entries {
		// Finder leaves UTF-8 names unmarked, so every test does too.
		w, err := z.CreateHeader(&zip.FileHeader{Name: e[0], Method: method, NonUTF8: true})
		if err != nil {
			t.Fatal(err)
		}
		if _, err := io.WriteString(w, e[1]); err != nil {
			t.Fatal(err)
		}
	}
	if err := z.Close(); err != nil {
		t.Fatal(err)
	}
	return out.Bytes()
}

func TestSpecExamples(t *testing.T) {
	data, err := os.ReadFile("spec/examples/cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Name     string
		Markdown string
		Entries  [][2]string
		Deflate  bool
		Accept   bool
		Fields   map[string]any
		Waiting  []string
	}
	if err := json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		t.Run(c.Name, func(t *testing.T) {
			var r *Report
			var err error
			if c.Entries == nil {
				r, err = ParseMarkdown([]byte(c.Markdown))
			} else {
				method := zip.Store
				if c.Deflate {
					method = zip.Deflate
				}
				b := bundle(t, method, c.Entries)
				r, err = ParseBundle(bytes.NewReader(b), int64(len(b)), 1<<20)
			}
			if !c.Accept {
				if !errors.Is(err, ErrInvalid) {
					t.Fatalf("want invalid, got %v", err)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			for key, want := range c.Fields {
				if r.Fields[key] != want {
					t.Errorf("%s: got %v, want %v", key, r.Fields[key], want)
				}
			}
			var waiting []string
			for _, f := range r.Later {
				waiting = append(waiting, f.Path)
			}
			if !reflect.DeepEqual(waiting, c.Waiting) {
				t.Errorf("waiting for %v, want %v", waiting, c.Waiting)
			}
		})
	}
}
