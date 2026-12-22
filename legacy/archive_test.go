package legacy

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"testing/fstest"
)

func TestArchive(t *testing.T) {
	d := NewDraft("yes")
	if err := d.Attach("🌲.log", "text/plain", "example.org/log/v1", []byte("payload")); err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := d.WriteToZIP(&buf); err != nil {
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
	for _, name := range []string{"../escape", "manifest.json", "feedback.yaml", "extra"} {
		f, err := os.CreateTemp(t.TempDir(), "bundle")
		if err != nil {
			t.Fatal(err)
		}
		z := zip.NewWriter(f)
		raw, _ := EncodeManifest(NewDraft("hi").Manifest)
		for _, entry := range []string{"feedback.yaml", name} {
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

func openTestBundle(t *testing.T, d *Draft) *Bundle {
	t.Helper()
	f, err := os.CreateTemp(t.TempDir(), "layer")
	if err != nil {
		t.Fatal(err)
	}
	if err = d.WriteToZIP(f); err != nil {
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

func TestLayers(t *testing.T) {
	first := NewDraft("base")
	second := NewDraft("addendum")
	for _, d := range []*Draft{first, second} {
		if err := d.Attach("log.txt", "text/plain", "file", []byte(d.Manifest.Message)); err != nil {
			t.Fatal(err)
		}
	}
	a := openTestBundle(t, first)
	b := openTestBundle(t, second)
	view, err := Layers(a, b)
	if err != nil {
		t.Fatal(err)
	}
	paths := []string{
		"layers/0001-" + a.Manifest().ID.String() + "/feedback.yaml",
		"layers/0002-" + b.Manifest().ID.String() + "/feedback.yaml",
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
	if _, err := Layers(a, openTestBundle(t, second)); err == nil {
		t.Fatal("shadowed evidence")
	}
}

func TestClosedViews(t *testing.T) {
	b := openTestBundle(t, NewDraft("base"))
	other := openTestBundle(t, NewDraft("note"))
	sources := []*Bundle{b, other}
	view, err := Layers(sources...)
	if err != nil {
		t.Fatal(err)
	}
	sources[0] = other
	for _, v := range []fs.FS{b, view} {
		for _, path := range []string{"", "/feedback.yaml", "../feedback.yaml", "artifacts//foo", "./feedback.yaml"} {
			if _, err := v.Open(path); !errors.Is(err, fs.ErrInvalid) {
				t.Errorf("%q: %v", path, err)
			}
		}
	}
	for range 2 {
		if err := b.Close(); err != nil {
			t.Fatal(err)
		}
	}
	for _, v := range []fs.FS{b, view} {
		if _, err := fs.ReadDir(v, "."); !errors.Is(err, fs.ErrClosed) {
			t.Fatal(err)
		}
	}
	if _, err := Layers(b); !errors.Is(err, fs.ErrClosed) {
		t.Fatal(err)
	}
	if _, err := b.Review(); !errors.Is(err, fs.ErrClosed) {
		t.Fatal(err)
	}
}

func TestYAMLValues(t *testing.T) {
	for _, value := range []string{"2026-12-21", "001", "true", "yes", "null", "a\nb\n", "a\u0085b", "<<", "!tag", "a\u2028b"} {
		m := NewDraft(value).Manifest
		raw, err := EncodeManifest(m)
		if err != nil {
			t.Fatal(err)
		}
		got, err := parseYAML(raw)
		if err != nil || got.Message != value {
			t.Errorf("%q became %q (%v)", value, got.Message, err)
		}
	}
	d := NewDraft("example")
	if err := d.Attach("a", "text/plain", "file", []byte("12345678")); err != nil {
		t.Fatal(err)
	}
	raw, err := EncodeManifest(d.Manifest)
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"010", "0x8", "8_0", "+8", "!!int 8", "8.0"} {
		if _, err := parseYAML(bytes.Replace(raw, []byte("size: 8"), []byte("size: "+bad), 1)); err == nil {
			t.Error(bad)
		}
	}
	for _, suffix := range []string{"app: ~", "app:", "app: &a test", "app: !custom test", "app: 2026-12-21", "app: true", "app: [test]", strings.Repeat("#", MaxManifest)} {
		if _, err := parseYAML(append(raw, []byte(suffix)...)); err == nil {
			t.Error("accepted ambiguous YAML")
		}
	}
}

func TestLocalReview(t *testing.T) {
	d := NewDraft("contact demo@example.test")
	if err := d.Attach("private.txt", "text/plain", "file", []byte("token=synthetic")); err != nil {
		t.Fatal(err)
	}
	if err := d.Attach("image.png", "image/png", "file", []byte("binary")); err != nil {
		t.Fatal(err)
	}
	checks, err := d.Review()
	if err != nil {
		t.Fatal(err)
	}
	if len(checks) != 3 || strings.Join(checks[0].Flags, ",") != "email" || strings.Join(checks[1].Flags, ",") != "credential" || checks[2].Index != 2 || checks[2].Status != "unchecked" {
		t.Fatal(checks)
	}
	encoded, _ := json.Marshal(checks)
	for _, s := range []string{"private", "example", "synthetic"} {
		if bytes.Contains(encoded, []byte(s)) {
			t.Fatal("leaked input")
		}
	}
	b := openTestBundle(t, d)
	if got, err := b.Review(); err != nil || !reflect.DeepEqual(got, checks) {
		t.Fatal(got, err)
	}
	d.Parts[d.Manifest.Artifacts[0].ID][0] = 'X'
	if got, err := d.Review(); err == nil || got != nil {
		t.Fatal("accepted changed bytes")
	}
}

func TestDirectorySnapshot(t *testing.T) {
	d := NewDraft("a folder")
	if err := d.Attach("sample", "text/plain", "file", []byte("abc")); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	raw, err := EncodeManifest(d.Manifest)
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(filepath.Join(dir, manifestName), raw, 0600); err != nil {
		t.Fatal(err)
	}
	if err = os.Mkdir(filepath.Join(dir, "artifacts"), 0700); err != nil {
		t.Fatal(err)
	}
	member := d.Manifest.Artifacts[0].Path()
	path := filepath.Join(dir, member)
	if err = os.WriteFile(path, []byte("abc"), 0600); err != nil {
		t.Fatal(err)
	}
	b, err := OpenBundle(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	if err = os.WriteFile(path, []byte("def"), 0600); err != nil {
		t.Fatal(err)
	}
	if data, err := fs.ReadFile(b, member); err != nil || string(data) != "abc" {
		t.Fatal("snapshot changed", err)
	}
	if _, err = OpenBundle(dir); err == nil {
		t.Fatal("bad digest accepted")
	}
	if err = os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if err = os.Symlink(filepath.Join(dir, manifestName), path); err == nil {
		if _, err = OpenBundle(dir); err == nil {
			t.Fatal("linked file accepted")
		}
	}
}

func TestReportSubject(t *testing.T) {
	d := NewDraft("Playback stopped")
	d.Manifest.Subject = strings.Repeat("🌲", 120)
	d.Manifest.SubjectSource = "generated"
	var buf bytes.Buffer
	if err := d.WriteToZIP(&buf); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "report.ufb")
	if err := os.WriteFile(file, buf.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	b, err := OpenBundle(file)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	if b.Manifest().Subject != d.Manifest.Subject || b.Manifest().SubjectSource != "generated" {
		t.Fatal("subject changed during export")
	}
	for _, tc := range []struct{ subject, source, message string }{
		{"Subject", "", ""}, {"", "generated", "note"}, {"Subject", "unknown", "note"},
		{"  ", "", "note"}, {"a\nb", "", "note"}, {"a\rb", "", "note"},
		{strings.Repeat("🌲", 121), "", "note"},
	} {
		m := NewDraft(tc.message).Manifest
		m.Subject, m.SubjectSource = tc.subject, tc.source
		data, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := ParseManifest(data); err == nil {
			t.Errorf("accepted invalid subject fields %+v", tc)
		}
	}
}

func TestReportingApp(t *testing.T) {
	d := NewDraft("note")
	m := &d.Manifest
	m.Subject, m.SubjectSource = "Playback", "generated"
	m.App, m.Component, m.TraceID = "Player", "Queue", strings.Repeat("a", 32)
	m.ReportingApp, m.ReportingAppVersion = strings.Repeat("🌲", 120), "sample@example.org"
	raw, err := EncodeManifest(*m)
	if err != nil {
		t.Fatal(err)
	}
	got, err := parseYAML(raw)
	if err != nil || got.ReportingApp != m.ReportingApp || got.ReportingAppVersion != m.ReportingAppVersion || got.App != m.App {
		t.Fatal("reporting context changed", err)
	}
	checks, err := d.Review()
	if err != nil || len(checks[0].Flags) == 0 {
		t.Fatal("missing privacy flag", err)
	}
	for _, value := range []string{"", " ", "x\n", "\rx", strings.Repeat("🌲", 121)} {
		for _, pair := range [][2]string{{value, "1"}, {"Reporter", value}} {
			m.ReportingApp, m.ReportingAppVersion = pair[0], pair[1]
			if m.Validate() == nil {
				t.Error("accepted invalid reporting context")
			}
		}
	}
}

func TestLegacySubject(t *testing.T) {
	m := NewDraft("hello").Manifest
	m.Subject = "Example"
	m.SubjectSource = "generated"
	data, err := EncodeManifest(m)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(data, []byte("subject: ")) || bytes.Contains(data, []byte("title")) {
		t.Fatal("noncanonical manifest")
	}
	legacy, err := parseYAML(bytes.ReplaceAll(data, []byte("subject"), []byte("title")))
	if err != nil || !reflect.DeepEqual(legacy, m) {
		t.Fatal("legacy YAML", err)
	}
	payload, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(payload, []byte(`"subject":`)) || bytes.Contains(payload, []byte("title")) {
		t.Fatal("noncanonical declaration")
	}
	var stored Manifest
	if err := json.Unmarshal(bytes.ReplaceAll(payload, []byte("subject"), []byte("title")), &stored); err != nil || !reflect.DeepEqual(stored, m) {
		t.Fatal("legacy stored record", err)
	}
	// A receiver can serialize absent optional fields as explicit JSON nulls.
	empty := strings.NewReplacer(`"generated"`, "null", `"Example"`, "null").Replace(string(payload))
	if got, err := ParseManifest([]byte(empty)); err != nil || got.Subject != "" || got.SubjectSource != "" {
		t.Fatal("nullable subject", err)
	}
	for _, bad := range []string{
		strings.Replace(string(payload), "subjectSource", "titleSource", 1),
		strings.Replace(string(payload), "subject", "title", 1),
		strings.Replace(string(payload), "{", `{"title":"Example",`, 1),
	} {
		if _, err := ParseManifest([]byte(bad)); err == nil {
			t.Fatal("accepted mixed subject", bad)
		}
	}
}

func TestManifestSchemaMigration(t *testing.T) {
	m := NewDraft("report").Manifest
	data, err := EncodeManifest(m)
	if err != nil {
		t.Fatal(err)
	}
	key := "$schema: \"" + ManifestSchema + "\""
	if !strings.HasPrefix(string(data), key+"\n") {
		t.Fatal("missing combined schema")
	}
	old := "ufb: \"" + Version + "\""
	legacy := strings.Replace(string(data), key, old, 1)
	if got, err := parseYAML([]byte(legacy)); err != nil || !reflect.DeepEqual(got, m) {
		t.Fatalf("legacy YAML changed: %v", err)
	}
	for _, k := range []string{old + "\n" + key, "$schema: \"" + FeedbackSchema + "\"", key + "\n" + key} {
		if _, err := parseYAML([]byte(strings.Replace(string(data), key, k, 1))); err == nil {
			t.Errorf("accepted %q", k)
		}
	}
}
