package sink

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
)

const testID = "192e61c0-5fc0-482a-a038-e660781455f2"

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
	data, err := os.ReadFile("../drafts/spec/examples/cases.json")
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

func serveTest(t *testing.T) (*Handler, *httptest.Server) {
	t.Helper()
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	h := &Handler{Store: store}
	server := httptest.NewServer(h)
	t.Cleanup(server.Close)
	return h, server
}

func request(t *testing.T, method, url, kind string, body []byte) (int, []byte) {
	t.Helper()
	req, err := http.NewRequest(method, url, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Content-Type", kind)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	data, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	return res.StatusCode, data
}

func TestReportIsReadableOnDisk(t *testing.T) {
	h, server := serveTest(t)
	b := bundle(t, zip.Deflate, [][2]string{
		{"feedback.md", "---\nid: " + testID + "\n---\nHi\n"},
		{"attachments/Screenshot 12.png", "pixels"},
		{"extra/deep/thing.bin", "kept"},
	})
	if code, body := request(t, "POST", server.URL+"/feedback", "application/zip", b); code != 204 {
		t.Fatal(code, string(body))
	}
	for path, want := range map[string]string{"attachments/Screenshot 12.png": "pixels", "extra/deep/thing.bin": "kept"} {
		got, err := os.ReadFile(h.Store.path(testID, "report", path))
		if err != nil || string(got) != want {
			t.Errorf("%s: %q, %v", path, got, err)
		}
	}
}

func TestLimits(t *testing.T) {
	h, server := serveTest(t)
	h.MaxBytes, h.MaxUnpacked = 4096, 8192
	bomb := bundle(t, zip.Deflate, [][2]string{{"feedback.md", "Hi"}, {"attachments/a", strings.Repeat("0", 1<<20)}})
	if len(bomb) > 4096 {
		t.Fatal("the bomb should fit in a request")
	}
	if code, _ := request(t, "POST", server.URL+"/feedback", "application/zip", bomb); code != 413 {
		t.Error("bomb:", code)
	}
	if code, _ := request(t, "POST", server.URL+"/feedback", "text/markdown", bytes.Repeat([]byte("a"), 4097)); code != 413 {
		t.Error("long text:", code)
	}
	later := fmt.Sprintf("---\nfiles:\n  - path: attachments/a\n    size: 9000\n    sha256: %064d\n    later: true\n---\nHi", 0)
	if code, _ := request(t, "POST", server.URL+"/feedback", "text/markdown", []byte(later)); code != 413 {
		t.Error("late file:", code)
	}
	left, err := os.ReadDir(filepath.Join(h.Store.dir, "incoming"))
	if err != nil || len(left) != 0 {
		t.Error("refused reports left files behind", left, err)
	}
}

func TestSimultaneousRetriesStoreOneReport(t *testing.T) {
	h, server := serveTest(t)
	body := []byte("---\nid: " + testID + "\n---\nHi\n")
	var group sync.WaitGroup
	for range 20 {
		group.Go(func() {
			res, err := http.Post(server.URL+"/feedback", "text/markdown", bytes.NewReader(body))
			if err != nil {
				t.Error(err)
				return
			}
			res.Body.Close()
			if res.StatusCode != 204 {
				t.Error(res.StatusCode)
			}
		})
	}
	group.Wait()
	entries, err := os.ReadDir(h.Store.dir)
	if err != nil || len(entries) != 2 { // The report and the incoming folder.
		t.Fatal(entries, err)
	}
}

func TestRemovedReportStaysRemoved(t *testing.T) {
	h, server := serveTest(t)
	sum := "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	body := []byte("---\nid: " + testID + "\nfiles:\n  - path: attachments/a.log\n    size: 3\n    sha256: " + sum + "\n    later: true\n---\nHi\n")
	code, data := request(t, "POST", server.URL+"/feedback", "text/markdown", body)
	var answer struct{ Uploads map[string]string }
	if err := json.Unmarshal(data, &answer); err != nil || code != 200 {
		t.Fatal(code, err)
	}
	if err := h.Store.Remove(testID); err != nil {
		t.Fatal(err)
	}
	if code, _ := request(t, "POST", server.URL+"/feedback", "text/markdown", body); code != 410 {
		t.Error("repeat:", code)
	}
	if code, _ := request(t, "PUT", answer.Uploads["attachments/a.log"], "application/octet-stream", []byte("abc")); code != 410 {
		t.Error("upload:", code)
	}
	if _, err := os.Stat(h.Store.path(testID, "report")); !errors.Is(err, os.ErrNotExist) {
		t.Error("contents remain", err)
	}
}

func TestOtherSitesNeedPermission(t *testing.T) {
	h, server := serveTest(t)
	allowed := func() string {
		req, _ := http.NewRequest("OPTIONS", server.URL+"/feedback", nil)
		req.Header.Set("Origin", "https://example.org")
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		return res.Header.Get("Access-Control-Allow-Origin")
	}
	if got := allowed(); got != "" {
		t.Error("closed sink allowed", got)
	}
	h.AnyOrigin = true
	if got := allowed(); got != "*" {
		t.Error("open sink refused", got)
	}
}
