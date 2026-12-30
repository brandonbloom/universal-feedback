package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/brandonbloom/universal-feedback/sink"
)

func TestSendWritesTheReport(t *testing.T) {
	store, err := sink.OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	site := httptest.NewServer(&sink.Handler{Store: store, Name: "Test", Visibility: "private", Tracker: true})
	t.Setenv("UFB_URL", site.URL)
	t.Setenv("TMPDIR", t.TempDir())
	file := filepath.Join(t.TempDir(), "notes.txt")
	if err := os.WriteFile(file, []byte("sample"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"send", "--message", "It froze", "--subject", "Froze", file}); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"send"}, {"send", "--subject", "x", file}, {"send", file, file}} {
		if err := run(args); err == nil {
			t.Error("accepted", args)
		}
	}

	site.Config.Handler = nil // Every request now gets a 404.
	if err := run([]string{"send", "--message", "Again"}); err == nil {
		t.Error("sent to nowhere")
	}
}

func TestKeepARefusedReport(t *testing.T) {
	t.Setenv("TMPDIR", t.TempDir())
	dir := t.TempDir()
	path := filepath.Join(dir, "in.ufb")
	if err := run([]string{"pack", "--message", "It froze", path}); err != nil {
		t.Fatal(err)
	}
	r := open(t, path)
	message := keep(r).Error()
	saved := strings.Trim(message[strings.Index(message, `"`):], `"`)
	if again := open(t, saved); again.Field("id") != r.Field("id") {
		t.Error("the copy is another report")
	}
}

func TestAppCommands(t *testing.T) {
	t.Setenv("UFB_APP", t.TempDir())
	if err := run([]string{"app", "open"}); err == nil || !strings.Contains(err.Error(), "ufb app --help") {
		t.Error(err)
	}
	if err := run([]string{"app", "reports"}); err == nil || !strings.Contains(err.Error(), "UFB_APP") {
		t.Error(err)
	}
}

func TestFlagStyles(t *testing.T) {
	dir := t.TempDir()
	for i, args := range [][]string{
		{"--message", "Slow", "--field", "colors=red, blue", "--field", "size=2"},
		{"-message", "Slow", "-field", "colors=red, blue", "-field=size=2"}, // Installed login jobs use one dash.
	} {
		path := filepath.Join(dir, string(rune('a'+i))+".ufb")
		// Flags can follow the arguments.
		if err := run(append([]string{"pack", path}, args...)); err != nil {
			t.Fatal(err)
		}
		if r := open(t, path); r.Message != "Slow" || r.Field("colors") != "red, blue" || r.Field("size") != "2" {
			t.Error(r.Message, r.Fields)
		}
	}
	for want, args := range map[string][]string{
		"unknown flag --mesage":       {"send", "--mesage", "x"},
		`unknown command "sned"`:      {"sned"},
		"see ufb tracker read --help": {"tracker", "read", "x"},
		"expected REPORT PATH":        {"cat", "x"},
	} {
		if err := run(args); err == nil || !strings.Contains(err.Error(), want) {
			t.Error(args, err)
		}
	}
}
