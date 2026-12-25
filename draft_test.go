package ufb

import (
	"bytes"
	"errors"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestDraftRoundTrip(t *testing.T) {
	d := NewDraft("")
	d.Fields["subject"] = "Say \"no\": 2.50 \\ #1\n---\nid: x"
	d.Fields["app"] = "yes"
	d.Fields["needs quoting"] = "\u2028\x07é📷"
	files := map[string]string{}
	attach := func(name, data string) string {
		path := d.Attach(name, []byte(data))
		files[path] = data
		return path
	}
	shot := attach("Bild & Ton #1 100%.png", "pixels")
	for name, want := range map[string]string{
		"../../etc/passwd":       "attachments/-..-etc-passwd",
		"CON.txt":                "attachments/_CON.txt",
		"":                       "attachments/file",
		"trace?.log":             "attachments/trace-.log",
		"dots. . ":               "attachments/dots",
		"\xff.bin":               "attachments/-.bin",
		"bild & ton #1 100%.PNG": "attachments/bild & ton #1 100% (2).PNG",
	} {
		if got := attach(name, "for "+want); got != want {
			t.Errorf("%q became %q, want %q", name, got, want)
		}
	}
	if long := attach(strings.Repeat("é", 300)+".log", "long"); len(filepath.Base(long)) > 255 || !strings.HasSuffix(long, ".log") {
		t.Errorf("long name became %q", long)
	}
	if err := d.AddData("system.json", []byte("{}")); err != nil {
		t.Fatal(err)
	}
	files["data/system.json"] = "{}"
	if d.AddData("system.json", nil) == nil || d.AddData("../x", nil) == nil {
		t.Error("accepted a taken or unsafe data name")
	}
	d.Message = "Before\n\n" + Place(shot, "The [odd] bit") + "\n\nAfter"

	var out bytes.Buffer
	size, err := d.WriteTo(&out)
	if err != nil || size != int64(out.Len()) {
		t.Fatal(size, out.Len(), err)
	}
	r, err := ParseBundle(bytes.NewReader(out.Bytes()), size, MaxUnpacked)
	if err != nil {
		t.Fatal(err)
	}
	if r.Message != d.Message {
		t.Errorf("message became %q", r.Message)
	}
	for name, want := range d.Fields {
		if r.Field(name) != want {
			t.Errorf("%s became %q", name, r.Field(name))
		}
	}
	if !slices.Equal(r.Paths(), slices.Sorted(maps.Keys(files))) {
		t.Error(r.Paths())
	}
	for path, want := range files {
		data, _, err := r.Text(path)
		if err != nil || string(data) != want {
			t.Errorf("%s: %q, %v", path, data, err)
		}
	}
}

func TestOpenFolder(t *testing.T) {
	dir := t.TempDir()
	write := func(name, data string) {
		t.Helper()
		path := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("feedback.md", "Hi")
	write("attachments/a.log", "abc")
	r, err := Open(dir, 100)
	if err != nil {
		t.Fatal(err)
	}
	if data, _, err := r.Text("attachments/a.log"); err != nil || string(data) != "abc" {
		t.Error(string(data), err)
	}
	r.Close()
	if _, err := Open(dir, 4); !errors.Is(err, ErrTooLarge) {
		t.Error("limit:", err)
	}
	write("private.txt", "secret")
	if _, err := Open(dir, 100); err == nil {
		t.Error("took an unrelated file")
	}
	if r, err := Open(filepath.Join(dir, "feedback.md"), 100); err != nil || r.Message != "Hi" {
		t.Error(err)
	}
}

func TestScreen(t *testing.T) {
	d := NewDraft("My password: hunter2hunter2")
	d.Attach("mail me@example.org.txt", []byte("nothing"))
	d.Attach("picture.png", []byte{0, 1})
	r, err := d.Report()
	if err != nil {
		t.Fatal(err)
	}
	found, err := r.Screen()
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(found.Flags[MarkdownName], []string{"credential"}) ||
		!slices.Equal(found.Flags["attachments/mail me@example.org.txt"], []string{"email"}) ||
		!slices.Equal(found.Unchecked, []string{"attachments/picture.png"}) {
		t.Error(found)
	}
}

func TestDiscover(t *testing.T) {
	var body string
	var status int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.URL.Path != "/.well-known/ufb.json" || req.Header.Get("Cookie") != "" {
			t.Error(req.URL, req.Header)
		}
		w.Header().Set("Location", "/.well-known/ufb.json")
		w.WriteHeader(status)
		io.WriteString(w, body)
	}))
	defer server.Close()
	try := func(code int, text string) (*Site, error) {
		status, body = code, text
		return Client{}.Discover(t.Context(), server.URL+"/some/page?q=1")
	}
	site, err := try(200, `{"name":"Board","visibility":"everyone?","send":{"url":"/in","extra":1},"tracker":{"reports":"/r"},"new":{}}`)
	if err != nil {
		t.Fatal(err)
	}
	if site.Send.URL != server.URL+"/in" || site.Tracker.Reports != server.URL+"/r" || site.Visibility != "" {
		t.Error(site)
	}
	for name, c := range map[string]struct {
		code int
		body string
	}{
		"redirect":    {302, `{"send":{"url":"/in"}}`},
		"missing":     {404, ``},
		"not JSON":    {200, `<html>`},
		"no address":  {200, `{"name":"x"}`},
		"plain HTTP":  {200, `{"send":{"url":"http://example.org/in"}}`},
		"credentials": {200, `{"send":{"url":"https://a:b@example.org/in"}}`},
		"scheme":      {200, `{"send":{"url":"file:///etc/passwd"}}`},
		"too long":    {200, `{"send":{"url":"/in"},"x":"` + strings.Repeat("a", 32<<10) + `"}`},
	} {
		if site, err := try(c.code, c.body); err == nil {
			t.Error("accepted", name, site)
		}
	}
	if _, err := (Client{}).Discover(t.Context(), "http://example.org"); err == nil {
		t.Error("asked a public site without HTTPS")
	}
}

func TestPublicSitesCannotPointInside(t *testing.T) {
	base, _ := parseAddress("https://93.184.215.14/")
	for _, address := range []string{"http://127.0.0.1:8788/x", "https://localhost/x", "https://10.0.0.1/x", "https://[::1]/x", "https://169.254.169.254/x", "https://192.168.1.1/"} {
		if got, err := resolve(t.Context(), base, address); err == nil {
			t.Error("accepted", got)
		}
	}
	if got, err := resolve(t.Context(), base, "/in"); err != nil || got != "https://93.184.215.14/in" {
		t.Error(got, err)
	}
}
