package legacy

import (
	"errors"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"testing"
)

func TestSendChecks(t *testing.T) {
	local := SendCheck{ID: "proof", IfMissing: "image", Message: "Add a screenshot?", WhenContains: "[UI].*"}
	remote := SendCheck{ID: "proof", IfMissing: "video", Message: "Add a recording?"}
	checks := SendChecks{
		Local:      []SendCheck{local, remote},
		Discovered: []SendCheck{remote, local},
	}
	m := Manifest{Message: "broken [ui].* here"}
	want := []SendFinding{{Check: local}, {Check: remote, Discovered: true}}
	if got := checks.Evaluate(m); !slices.Equal(got, want) {
		t.Fatal(got)
	}
	m.Message = "broken UI here"
	if got := checks.Evaluate(m); !slices.Equal(got, want[1:]) {
		t.Fatal(got)
	}
	m.Message = "[UI].*"
	m.Artifacts = []Artifact{{MediaType: "image/png"}, {MediaType: "video/mp4"}}
	if got := checks.Evaluate(m); len(got) != 0 {
		t.Fatal(got)
	}
	checks.Local = []SendCheck{
		{ID: "text", IfMissing: "message", Message: "Describe it?"},
		{ID: "file", IfMissing: "file", Message: "Include a file?"},
		{ID: "literal", IfMissing: "file", Message: "Exact?", WhenContains: "É"},
	}
	checks.Discovered = nil
	m = Manifest{Message: " \t "}
	if got := checks.Evaluate(m); len(got) != 2 {
		t.Fatal(got)
	}
	m.Message = "é"
	if got := checks.Evaluate(m); len(got) != 1 || got[0].Check.ID != "file" {
		t.Fatal(got)
	}
	m.Artifacts = []Artifact{{MediaType: "text/plain"}}
	if got := checks.Evaluate(m); len(got) != 0 {
		t.Fatal(got)
	}
	checks.Local = make([]SendCheck, 17)
	checks.Local[0] = remote
	if got := checks.Evaluate(m); len(got) != 0 {
		t.Fatal(got)
	}
}

const descriptorStart = `{"$schema":"` + DestinationSchema + `","sendChecks":[`
const exampleRule = `{"id":"a-1","ifMissing":"image","message":"Screenshot?"}`
const descriptor = descriptorStart + exampleRule + `]}`

func TestParseSendChecks(t *testing.T) {
	for _, bad := range []string{
		"null", "[]", "42", `{}`,
		strings.Replace(exampleRule, "id", "ID", 1),
		strings.Replace(exampleRule, "image", "audio", 1),
		strings.Replace(exampleRule, "a-1", "1a", 1),
		strings.Replace(exampleRule, "Screenshot?", `x\ty`, 1),
		strings.Replace(exampleRule, "Screenshot?", `x\u007f`, 1),
		strings.Replace(exampleRule, "Screenshot?", `\ud800`, 1),
	} {
		got, err := ParseSendChecks([]byte(descriptorStart + bad + "," + exampleRule + "]}"))
		if err != nil || len(got) != 1 || got[0].Message != "Screenshot?" {
			t.Fatal(bad, got, err)
		}
	}
	for _, extra := range []string{`"unknown":1`, `"message":"again"`, `"whenContains":""`, `"whenContains":null`, `"whenContains":"  "`, `"whenContains":2`} {
		got, err := ParseSendChecks([]byte(strings.Replace(descriptor, "}]", ","+extra+"}]", 1)))
		if err != nil || len(got) != 0 {
			t.Fatal(extra, got, err)
		}
	}
	for _, bad := range []string{"{", strings.Replace(descriptor, "$schema", "$Schema", 1), strings.Replace(descriptor, Version, "other", 1), descriptor + strings.Repeat(" ", 32769-len(descriptor))} {
		if _, err := ParseSendChecks([]byte(bad)); err == nil {
			t.Fatal("accepted invalid descriptor")
		}
	}
	for n := 16; n <= 17; n++ {
		got, err := ParseSendChecks([]byte(descriptorStart + exampleRule + strings.Repeat(",null", n-1) + "]}"))
		if err != nil || len(got) != 17-n {
			t.Fatal(n, got, err)
		}
	}
}

func TestSendCheckLimits(t *testing.T) {
	c := SendCheck{
		ID:           strings.Repeat("a", 48),
		IfMissing:    "video",
		Message:      strings.Repeat("😀", 200),
		WhenContains: strings.Repeat("😀", 64),
	}
	if !c.valid() {
		t.Fatal("rejected inclusive limits")
	}
	for _, field := range []*string{&c.ID, &c.Message, &c.WhenContains} {
		*field += "a"
		if c.valid() {
			t.Fatal("accepted over limit")
		}
		*field = strings.TrimSuffix(*field, "a")
	}
}

func TestDiscoverSendChecks(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.RequestURI != "/.well-known/ufb.json" || r.ContentLength != 0 || r.Referer() != "" || r.Header.Get("Authorization") != "" || r.Header.Get("Cookie") != "" {
			t.Error("unexpected discovery request")
		}
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, descriptor+strings.Repeat(" ", 32768-len(descriptor)))
	}))
	defer s.Close()
	jar, _ := cookiejar.New(nil)
	u, _ := url.Parse(s.URL)
	jar.SetCookies(u, []*http.Cookie{{Name: "test", Value: "example"}})
	c := Client{Origin: s.URL + "/", HTTP: &http.Client{Jar: jar}}
	got, err := c.DiscoverSendChecks(t.Context())
	if err != nil || len(got) != 1 {
		t.Fatal(got, err)
	}
	for _, origin := range []string{"http://example.org", s.URL + "/path", s.URL + "?", s.URL + "#", strings.Replace(s.URL, "//", "//user@", 1)} {
		c.Origin = origin
		if _, err := c.DiscoverSendChecks(t.Context()); err == nil {
			t.Error(origin)
		}
	}
	redirect := httptest.NewServer(http.RedirectHandler(s.URL+"/.well-known/ufb.json", 302))
	defer redirect.Close()
	c.Origin = redirect.URL
	if _, err := c.DiscoverSendChecks(t.Context()); !errors.Is(err, StatusError(302)) {
		t.Fatal(err)
	}
	oversized := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, descriptor+strings.Repeat(" ", 32769-len(descriptor)))
	}))
	defer oversized.Close()
	c.Origin = oversized.URL
	if _, err := c.DiscoverSendChecks(t.Context()); err == nil {
		t.Fatal("accepted oversized response")
	}
}

func TestFirstValidRule(t *testing.T) {
	entries := `{"id":"a-1","ifMissing":"image","message":" "},
 {"id":"a-1","ifMissing":"image","message":"\ud83d\ude00","whenContains":"\\ud800"},`
	got, err := ParseSendChecks([]byte(descriptorStart + entries + exampleRule + "]}"))
	if err != nil || len(got) != 1 || got[0].Message != "😀" || got[0].WhenContains != `\ud800` {
		t.Fatal(got, err)
	}
}
