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
	if err := run([]string{"send", "-message", "It froze", "-subject", "Froze", file}); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"send"}, {"send", "-subject", "x", file}, {"send", file, file}} {
		if err := run(args); err == nil {
			t.Error("accepted", args)
		}
	}

	site.Config.Handler = nil // Every request now gets a 404.
	if err := run([]string{"send", "-message", "Again"}); err == nil {
		t.Error("sent to nowhere")
	}
}

func TestKeepARefusedReport(t *testing.T) {
	t.Setenv("TMPDIR", t.TempDir())
	dir := t.TempDir()
	path := filepath.Join(dir, "in.ufb")
	if err := pack([]string{"-message", "It froze", path}); err != nil {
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
	if err := run([]string{"app", "open"}); err == nil || !strings.Contains(err.Error(), "ufb app send") {
		t.Error(err)
	}
	if err := run([]string{"app", "reports"}); err == nil || !strings.Contains(err.Error(), "UFB_APP") {
		t.Error(err)
	}
}
