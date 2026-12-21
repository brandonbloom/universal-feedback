package main

import (
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func TestMarkdownPack(t *testing.T) {
	dir := t.TempDir()
	source := filepath.Join(dir, "feedback.md")
	asset := filepath.Join(dir, "chosen.txt")
	id := "eadfdbd3-230e-42b1-a535-d5097c98558c"
	header := "---\n$schema: \"" + ufb.FeedbackSchema + "\"\nid: \"" + id + "\"\nsubject: \"Example\"\n---\n"
	body := "See [note](note.txt) and ![image](./sample.png) and [again](note.txt).\r\n" +
		"Unmapped [remote](https://example.invalid) and [other](other.txt).\n" +
		"`[example](note.txt)`\n\n~~~\n![example](note.txt)\n~~~\n"
	if err := os.WriteFile(source, []byte(header+body), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(asset, []byte("explicit"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, op := range []string{"inspect", "verify", "list"} {
		if err := run([]string{op, source}); err != nil {
			t.Fatal(err)
		}
	}
	offline := filepath.Join(dir, "offline.ufb")
	if err := pack([]string{"--markdown", source, "--resource", "https://example.invalid=" + asset, offline}); err != nil {
		t.Fatal(err)
	}
	local, err := ufb.OpenBundle(offline)
	if err != nil {
		t.Fatal(err)
	}
	defer local.Close()
	if m := local.Manifest(); len(m.Artifacts) != 1 || !strings.Contains(m.Message, "[remote]("+m.Artifacts[0].Path()+")") {
		t.Fatal("HTTPS reference was not replaced with the selected local copy")
	}
	plain := filepath.Join(dir, "plain.ufb")
	if err := pack([]string{"--markdown", source, plain}); err != nil {
		t.Fatal(err)
	}
	b, err := ufb.OpenBundle(plain)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	if m := b.Manifest(); m.ID.String() != id || m.Message != body || len(m.Artifacts) != 0 {
		t.Fatal("unexpected changes")
	}
	mapped := filepath.Join(dir, "mapped.ufb")
	if err := pack([]string{"--markdown", source, "--resource", "note.txt=" + asset, "--resource", "./sample.png=" + asset, mapped}); err != nil {
		t.Fatal(err)
	}
	converted, err := ufb.OpenBundle(mapped)
	if err != nil {
		t.Fatal(err)
	}
	defer converted.Close()
	m := converted.Manifest()
	if m.ID.String() == id || m.Subject != "Example" || len(m.Artifacts) != 2 {
		t.Fatal("invalid conversion")
	}
	want := strings.Replace(body, "(note.txt)", "("+m.Artifacts[1].Path()+")", 2)
	want = strings.Replace(want, "(./sample.png)", "("+m.Artifacts[0].Path()+")", 1)
	if m.Message != want {
		t.Fatalf("got %q, want %q", m.Message, want)
	}
	for _, a := range m.Artifacts {
		data, err := fs.ReadFile(converted, a.Path())
		if err != nil || string(data) != "explicit" {
			t.Fatal("resource not attached")
		}
	}
}

func TestMarkdownResourceErrors(t *testing.T) {
	for _, link := range []string{"../file", "http://example.invalid", "https://user@example.invalid", "https://example.invalid/?private", "/file", "a/../b", "a\\b", "a#fragment", ""} {
		var mappings markdownResources
		if err := mappings.add(link + "=chosen"); err == nil {
			t.Errorf("accepted %s", link)
		}
	}
	for _, msg := range []string{"[unused](elsewhere)", "\\[escaped](file)", "`[code](file)`", "[ref][id]\n\n[id]: file", "[nested [name]](file)"} {
		if _, err := rewriteResources(msg, map[string]string{"file": "replacement"}); err == nil {
			t.Errorf("accepted %s", msg)
		}
	}
}
