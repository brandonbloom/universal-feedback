package sink

import (
	"bytes"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func draftReport(t *testing.T, d *ufb.Draft) *ufb.Report {
	t.Helper()
	r, err := d.Report()
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func discover(t *testing.T, address string) *ufb.Site {
	t.Helper()
	site, err := ufb.Client{}.Discover(t.Context(), address)
	if err != nil {
		t.Fatal(err)
	}
	return site
}

func TestLargeReportSendsFilesLater(t *testing.T) {
	h, server := serveTest(t)
	h.MaxBytes = 2048
	site := discover(t, server.URL)
	d := ufb.NewDraft("Hi")
	big := strings.Repeat("video", 1000)
	path := d.Attach("Movie #1.mov", []byte(big))
	r := draftReport(t, d)
	for range 2 { // A retry is safe.
		sent, err := ufb.Client{}.Send(t.Context(), site, r)
		if err != nil || len(sent.Missing) != 0 {
			t.Fatal(sent, err)
		}
	}
	_, stored, err := h.Store.open(d.Fields["id"])
	if err != nil || stored.Message != "Hi" {
		t.Fatal(stored, err)
	}
	var out bytes.Buffer
	w := recorder{&out, http.Header{}}
	if err := h.Store.download(w, d.Fields["id"]); err != nil {
		t.Fatal(err)
	}
	whole, err := ufb.ParseBundle(bytes.NewReader(out.Bytes()), int64(out.Len()), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	if data, _, err := whole.Text(path); err != nil || string(data) != big || len(whole.Later) != 0 {
		t.Error(len(data), whole.Later, err)
	}
	site.Send.Later = false
	if _, err := (ufb.Client{}).Send(t.Context(), site, r); !errors.Is(err, ufb.ErrTooLarge) {
		t.Error(err)
	}
	site.Send.Accepts = []string{"text/markdown"}
	if _, err := (ufb.Client{}).Send(t.Context(), site, r); !errors.Is(err, ufb.ErrUnsupported) {
		t.Error(err)
	}
}

type recorder struct {
	io.Writer
	header http.Header
}

func (r recorder) Header() http.Header { return r.header }
func (recorder) WriteHeader(int)       {}

func TestLateFileInRepeatIsKept(t *testing.T) {
	h, server := serveTest(t)
	d := ufb.NewDraft("Hi")
	path := d.Attach("a.log", []byte("abc"))
	later := "---\nid: " + d.Fields["id"] + "\nfiles:\n  - path: " + path +
		"\n    size: 3\n    sha256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\n    later: true\n---\nHi"
	if code, _ := request(t, "POST", server.URL+"/feedback", "text/markdown", []byte(later)); code != 200 {
		t.Fatal(code)
	}
	b := bundle(t, 0, [][2]string{{"feedback.md", later}, {path, "abc"}})
	if code, body := request(t, "POST", server.URL+"/feedback", "application/zip", b); code != 204 {
		t.Fatal(code, string(body))
	}
	r, err := h.Store.receipt(d.Fields["id"])
	if err != nil {
		t.Fatal(err)
	}
	if stored, err := h.Store.stored(d.Fields["id"], r); err != nil || len(stored.Uploads) != 0 {
		t.Error(stored, err)
	}
}

func TestTracker(t *testing.T) {
	h, server := serveTest(t)
	h.Tracker = true
	c := ufb.Client{}
	site := discover(t, server.URL)
	var sent []*ufb.Sent
	for _, text := range []string{"First <script>", "Second"} {
		d := ufb.NewDraft(text)
		d.Fields["subject"] = text
		s, err := c.Send(t.Context(), site, draftReport(t, d))
		if err != nil || s.Report == "" || s.Page == "" {
			t.Fatal(s, err)
		}
		sent = append(sent, s)
	}
	if sent[0].Ref != "#1" || sent[1].Ref != "#2" {
		t.Error(sent[0].Ref, sent[1].Ref)
	}

	answer := ufb.NewDraft("Here is the log.")
	path := answer.Attach("a.log", []byte("abc"))
	if err := c.Reply(t.Context(), sent[0].Report, draftReport(t, ufb.NewDraft("More words"))); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if err := c.Reply(t.Context(), sent[0].Report, draftReport(t, answer)); err != nil {
			t.Fatal(err)
		}
	}
	got, err := c.Read(t.Context(), sent[0].Report)
	if err != nil || len(got.Messages) != 2 || got.Messages[0].Text != "More words" || got.Messages[0].Bundle != "" || got.Messages[1].From != "reporter" {
		t.Fatal(got, err)
	}
	code, data := request(t, "GET", got.Messages[1].Bundle, "", nil)
	r, err := ufb.ParseBundle(bytes.NewReader(data), int64(len(data)), 1<<20)
	if code != 200 || err != nil || !slices.Equal(r.Paths(), []string{path}) {
		t.Fatal(code, err)
	}

	for _, page := range []string{server.URL + "/", got.Page} {
		if code, data := request(t, "GET", page, "", nil); code != 200 || !strings.Contains(string(data), "First &lt;script&gt;") || strings.Contains(string(data), "<script") {
			t.Error(page, code, string(data))
		}
	}

	reports, next, err := c.Reports(t.Context(), site.Tracker.Reports)
	if err != nil || next != "" || len(reports) != 2 || reports[0].Ref != "#2" || reports[1].Messages != nil {
		t.Fatal(reports, next, err)
	}
	if err := c.Remove(t.Context(), sent[0].Report); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Read(t.Context(), sent[0].Report); !gone(err, 410) {
		t.Error(err)
	}
	if err := c.Reply(t.Context(), sent[0].Report, draftReport(t, answer)); !gone(err, 410) {
		t.Error(err)
	}
	if _, err := c.Read(t.Context(), server.URL+"/reports/"+ufb.NewID()); !gone(err, 404) {
		t.Error(err)
	}
	if reports, _, err := c.Reports(t.Context(), site.Tracker.Reports); err != nil || len(reports) != 1 {
		t.Error(reports, err)
	}
	third, err := c.Send(t.Context(), site, draftReport(t, ufb.NewDraft("Third")))
	if err != nil || third.Ref != "#3" {
		t.Error(third, err)
	}
}

func gone(err error, code int) bool {
	var status *ufb.StatusError
	return errors.As(err, &status) && status.Code == code
}

func TestTrackerPages(t *testing.T) {
	h, server := serveTest(t)
	h.Tracker = true
	site := discover(t, server.URL)
	for range pageSize + 1 {
		if _, err := h.Store.Add(draftReport(t, ufb.NewDraft("Hi"))); err != nil {
			t.Fatal(err)
		}
	}
	reports, next, err := ufb.Client{}.Reports(t.Context(), site.Tracker.Reports)
	if err != nil || len(reports) != pageSize || next == "" {
		t.Fatal(len(reports), next, err)
	}
	if reports, next, err = (ufb.Client{}).Reports(t.Context(), next); err != nil || len(reports) != 1 || next != "" {
		t.Error(len(reports), next, err)
	}
}

func TestTrackerRefusesOtherSites(t *testing.T) {
	h, server := serveTest(t)
	h.Tracker, h.AnyOrigin = true, true
	for _, c := range []struct {
		name    string
		headers map[string]string
		method  string
		want    int
	}{
		{"tool", nil, "GET", 200},
		{"same page", map[string]string{"Sec-Fetch-Site": "same-origin"}, "GET", 200},
		{"link", map[string]string{"Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "navigate", "Sec-Fetch-Dest": "document"}, "GET", 200},
		{"frame", map[string]string{"Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "navigate", "Sec-Fetch-Dest": "iframe"}, "GET", 403},
		{"script", map[string]string{"Origin": "https://example.org"}, "GET", 403},
		{"no-cors", map[string]string{"Sec-Fetch-Site": "cross-site"}, "GET", 403},
		{"preflight", map[string]string{"Origin": "https://example.org"}, "OPTIONS", 403},
		{"rebinding", map[string]string{"Host": "evil.example"}, "GET", 403},
	} {
		req, _ := http.NewRequest(c.method, server.URL+"/reports", nil)
		for name, value := range c.headers {
			req.Header.Set(name, value)
		}
		req.Host = c.headers["Host"]
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != c.want || res.Header.Get("Access-Control-Allow-Origin") != "" {
			t.Error(c.name, res.StatusCode, res.Header)
		}
	}
	h.Tracker = false
	if code, _ := request(t, "GET", server.URL+"/reports", "", nil); code != 404 {
		t.Error("a sink listed reports:", code)
	}
}
