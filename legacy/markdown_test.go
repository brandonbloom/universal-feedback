package legacy

import (
	"bytes"
	"reflect"
	"strings"
	"testing"
)

const markdownHeader = "---\n$schema: \"" + FeedbackSchema + "\"\nid: \"eadfdbd3-230e-42b1-a535-d5097c98558c\"\n"

func TestMarkdownZIP(t *testing.T) {
	d := NewDraft("")
	d.Manifest.Subject = "Question"
	if err := d.Attach("note.txt", "text/plain", "file", []byte("abc")); err != nil {
		t.Fatal(err)
	}
	header, err := EncodeManifest(d.Manifest)
	if err != nil {
		t.Fatal(err)
	}
	for _, body := range []string{
		"",
		"\n# Heading\r\n---\r\n[local](" + d.Manifest.Artifacts[0].Path() + ")\n",
		"![remote](https://example.invalid/example.png) 🌲",
	} {
		text := "---\r\n" + strings.ReplaceAll(strings.Replace(string(header), ManifestSchema, FeedbackSchema, 1), "\n", "\r\n") + "---\r\n" + body
		m, err := ParseMarkdown([]byte(text))
		if err != nil {
			t.Fatal(err)
		}
		want := d.Manifest
		want.Message = body
		var buf bytes.Buffer
		draft := Draft{Manifest: m, Parts: d.Parts}
		if err := draft.WriteToZIP(&buf); err != nil {
			t.Fatal(err)
		}
		b, err := readArchive(&Bundle{}, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
		if err != nil {
			t.Fatal(err)
		}
		if !reflect.DeepEqual(b.Manifest(), want) {
			t.Fatal("report changed during conversion")
		}
		b.Close()
	}
}

func TestMarkdownText(t *testing.T) {
	body := strings.Repeat("🌲", MaxMessage)
	m, err := ParseMarkdown([]byte(markdownHeader + "---\n" + body))
	if err != nil || m.Message != body || m.ID.String() != "eadfdbd3-230e-42b1-a535-d5097c98558c" {
		t.Fatalf("text conversion failed: %v", err)
	}
}

func TestInvalidMarkdown(t *testing.T) {
	for name, text := range map[string]string{
		"no opening":    " " + markdownHeader + "---\ntext",
		"no closing":    markdownHeader + "---  \ntext",
		"conflict":      markdownHeader + "message: null\n---\nbody",
		"duplicate":     markdownHeader + "subject: a\nsubject: b\n---\nbody",
		"null":          "---\nnull\n---\nbody",
		"empty":         markdownHeader + "---",
		"blank":         markdownHeader + "---\n   \n",
		"invalid UTF-8": markdownHeader + "---\n\xff",
		"NUL":           markdownHeader + "---\nx\x00",
		"body length":   markdownHeader + "---\n" + strings.Repeat("a", MaxMessage+1),
		"header length": markdownHeader + "#" + strings.Repeat("x", MaxManifest) + "\n---\ntext",
		"file length":   strings.Repeat("x", MaxMarkdown+1),
	} {
		if _, err := ParseMarkdown([]byte(text)); err == nil {
			t.Errorf("accepted %s", name)
		}
	}
}

func TestMarkdownSchemaMigration(t *testing.T) {
	schema := "$schema: \"" + FeedbackSchema + "\""
	legacy := "ufb: \"" + Version + "\""
	raw := markdownHeader + "---\nA report"
	if m, err := ParseMarkdown([]byte(strings.Replace(raw, schema, legacy, 1))); err != nil || m.Version != Version {
		t.Fatalf("legacy Markdown changed: %v", err)
	}
	for _, key := range []string{legacy + "\n" + schema, "$schema: \"" + ManifestSchema + "\"", "$schema: null"} {
		if _, err := ParseMarkdown([]byte(strings.Replace(raw, schema, key, 1))); err == nil {
			t.Errorf("accepted %q", key)
		}
	}
}
