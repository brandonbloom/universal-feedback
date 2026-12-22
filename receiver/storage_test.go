package receiver

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

const collection = "/ufb/submissions"

func openTest(t *testing.T, path string) *Receiver {
	t.Helper()
	r, err := Open(path, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := r.Close(); err != nil {
			t.Error(err)
		}
	})
	return r
}

func encode(t *testing.T, v any) []byte {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func call(r *Receiver, method, path string, data []byte) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, "http://localhost"+path, bytes.NewReader(data))
	req.RemoteAddr = "127.0.0.1:1234"
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func check(t *testing.T, r *Receiver, method, path string, data []byte, status int) []byte {
	t.Helper()
	w := call(r, method, path, data)
	if w.Code != status {
		t.Fatalf("%s %s got %d want %d", method, path, w.Code, status)
	}
	return w.Body.Bytes()
}

func synthetic(data []byte) legacy.Manifest {
	a := legacy.Artifact{
		ID:        uuid.New(),
		Name:      "private.txt",
		Profile:   "file",
		MediaType: "text/plain",
		Size:      int64(len(data)),
		SHA256:    fmt.Sprintf("%x", sha256.Sum256(data)),
	}
	return legacy.Manifest{
		Version:   legacy.Version,
		ID:        uuid.New(),
		Message:   "synthetic",
		Artifacts: []legacy.Artifact{a},
	}
}

func TestConcurrentRetries(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	data := []byte("token=synthetic")
	m := synthetic(data)
	path := collection + "/" + m.ID.String()
	part := path + "/" + m.Artifacts[0].Path() + "?offset=0"
	n := legacy.Note{ID: uuid.New(), Message: "synthetic note"}
	race := func(method, url string, body []byte, success, retry int) {
		t.Helper()
		results := make(chan *httptest.ResponseRecorder, 8)
		for range cap(results) {
			go func() { results <- call(r, method, url, body) }()
		}
		count := 0
		var first string
		for range cap(results) {
			w := <-results
			if w.Code == success {
				count++
				if count == 1 {
					first = w.Body.String()
				} else if first != w.Body.String() {
					t.Fatal("different retry result")
				}
			} else if w.Code != retry {
				t.Fatal(w.Code)
			}
		}
		if success == retry && count != cap(results) || success != retry && count != 1 {
			t.Fatal(count)
		}
	}
	race("POST", collection, encode(t, m), 200, 200)
	race("POST", path+"/notes", encode(t, n), 200, 200)
	n.Message = "changed"
	check(t, r, "POST", path+"/notes", encode(t, n), 409)
	race("PUT", part, data, 200, 409)
	var got legacy.Submission
	if err := json.Unmarshal(check(t, r, "GET", path, nil, 200), &got); err != nil || len(got.Notes) != 1 || !got.Transfers[0].Complete {
		t.Fatal(got, err)
	}
	race("DELETE", path, nil, 204, 410)
	check(t, r, "POST", collection, encode(t, m), 410)
	check(t, r, "POST", path+"/notes", encode(t, n), 410)
	check(t, r, "PUT", part, data, 410)
	check(t, r, "GET", path+"/privacy", nil, 410)
	if err := r.db.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(m.ID[:])
		if b.Stats().KeyN != 1 || bytes.Contains(b.Get(metadata), []byte("synthetic")) || tx.Bucket(historyBucket).Sequence() != 0 {
			t.Error("retained evidence or reservation")
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}

func TestLateReviewAndUpgrade(t *testing.T) {
	db := filepath.Join(t.TempDir(), "test.db")
	r := openTest(t, db)
	data := []byte("token=synthetic")
	m := synthetic(data)
	binary := synthetic([]byte{0}).Artifacts[0]
	m.Artifacts = append(m.Artifacts, binary)
	path := collection + "/" + m.ID.String()
	part := path + "/" + m.Artifacts[0].Path()
	check(t, r, "POST", collection, encode(t, m), 200)
	check(t, r, "PUT", part+"?offset=0", data[:3], 200)
	check(t, r, "PUT", path+"/"+binary.Path()+"?offset=0", []byte{0}, 200)
	note := legacy.Note{ID: uuid.New(), Message: "sample@example.invalid"}
	check(t, r, "POST", path+"/notes", encode(t, note), 200)
	review := func(status string) []byte {
		t.Helper()
		raw := check(t, r, "GET", path+"/privacy", nil, 200)
		var checks []privacyCheck
		if err := json.Unmarshal(raw, &checks); err != nil || len(checks) != 4 || checks[1].Status != status || checks[2].Status != "unchecked" || checks[3].Flags[0] != "email" {
			t.Fatal(string(raw), err)
		}
		for _, secret := range []string{"private.txt", "synthetic", "sample@example.invalid", m.ID.String()} {
			if bytes.Contains(raw, []byte(secret)) {
				t.Fatal(string(raw))
			}
		}
		return raw
	}
	review("pending")
	check(t, r, "PUT", part+"?offset=3", data[3:], 200)
	expected := review("screened")
	if !bytes.Contains(expected, []byte("credential")) {
		t.Fatal(string(expected))
	}
	// Simulate an aggregate-only database with no history index.
	if err := r.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(m.ID[:])
		v, err := load(b)
		if err != nil {
			return err
		}
		v.Files = nil
		if err := save(b, v); err != nil {
			return err
		}
		return tx.DeleteBucket(historyBucket)
	}); err != nil {
		t.Fatal(err)
	}
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}
	r = openTest(t, db)
	if !bytes.Contains(check(t, r, "GET", collection, nil, 200), []byte(m.ID.String())) || !bytes.Equal(expected, review("screened")) {
		t.Fatal("upgrade lost report")
	}
	// A review is a record of intake. Downloads still verify the stored bytes.
	if err := r.db.Update(func(tx *bolt.Tx) error {
		return tx.Bucket(m.ID[:]).Delete(chunkKey(m.Artifacts[0].ID, 0))
	}); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(expected, review("screened")) {
		t.Fatal("cache miss")
	}
	check(t, r, "GET", part, nil, 500)
	if err := r.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(m.ID[:])
		v, err := load(b)
		if err != nil {
			return err
		}
		delete(v.Files, m.Artifacts[0].ID)
		return save(b, v)
	}); err != nil {
		t.Fatal(err)
	}
	check(t, r, "GET", path+"/privacy", nil, 500)
	check(t, r, "DELETE", path, nil, 204)
}

func TestAdmissionAndHistory(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	submit := func(status int) legacy.Manifest {
		m := synthetic([]byte("x"))
		m.Artifacts[0].Size = legacy.MaxBytes
		check(t, r, "POST", collection, encode(t, m), status)
		return m
	}
	first := submit(200)
	for range 29 {
		submit(200)
	}
	last := submit(200)
	rejected := submit(507)
	check(t, r, "POST", collection, encode(t, first), 200)
	check(t, r, "GET", collection+"/"+rejected.ID.String(), nil, 404)
	var history []legacy.Submission
	if err := json.Unmarshal(check(t, r, "GET", collection+"?limit=1", nil, 200), &history); err != nil || len(history) != 1 || history[0].ID != last.ID {
		t.Fatal(history, err)
	}
	path := collection + "/" + last.ID.String()
	check(t, r, "PUT", path+"/"+last.Artifacts[0].Path()+"?offset=0", []byte("x"), 200)
	check(t, r, "DELETE", path, nil, 204)
	check(t, r, "POST", collection, encode(t, rejected), 200)
	n := legacy.Note{Message: strings.Repeat("x", 16384)}
	notes := collection + "/" + first.ID.String() + "/notes"
	for range 7 {
		n.ID = uuid.New()
		check(t, r, "POST", notes, encode(t, n), 200)
	}
	check(t, r, "POST", notes, encode(t, n), 200)
	n.ID = uuid.New()
	check(t, r, "POST", notes, encode(t, n), 413)
}

func TestDocsFormPolicy(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	for _, host := range []string{"localhost:8787", "127.0.0.1:8787", "127.0.0.1:57704"} {
		for _, path := range []string{"/", "/builder.html", "/demo.html", "/app/", "/ufb", "/api/go.html"} {
			req := httptest.NewRequest("GET", "http://"+host+path, nil)
			req.RemoteAddr = "127.0.0.1:1234"
			w := httptest.NewRecorder()
			r.ServeHTTP(w, req)
			policy := w.Header().Get("Content-Security-Policy")
			want := host != "127.0.0.1:57704" && (path == "/" || path == "/builder.html")
			if strings.Contains(policy, "http://127.0.0.1:57704/feedback http://127.0.0.1:57704/up/;") != want {
				t.Errorf("%s%s unexpected policy: %s", host, path, policy)
			}
		}
	}
}

func TestMediaPreviewPolicy(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	for _, path := range []string{"/app/", "/demo.html"} {
		policy := call(r, "GET", path, nil).Header().Get("Content-Security-Policy")
		if !strings.Contains(policy, "media-src 'self' blob:;") {
			t.Errorf("%s missing local media policy: %s", path, policy)
		}
	}
}

func TestAccessBoundary(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	for _, tc := range []struct {
		peer, host, origin, site string
		want                     int
	}{
		{"[::1]:1", "[::1]:80", "", "none", 200},
		{"127.0.0.1:1", "localhost", "http://localhost", "same-origin", 200},
		{"192.0.2.1:1", "localhost", "", "", 403},
		{"127.0.0.1:1", "example.invalid", "", "", 403},
		{"127.0.0.1:1", "localhost", "null", "", 403},
		{"127.0.0.1:1", "localhost", "http://localhost:1234", "", 403},
		{"127.0.0.1:1", "localhost", "", "same-site", 403},
		{"127.0.0.1:1", "localhost", "", "cross-site", 403},
	} {
		req := httptest.NewRequest("GET", "/ufb", nil)
		req.RemoteAddr = tc.peer
		req.Host = tc.host
		if tc.origin != "" {
			req.Header.Set("Origin", tc.origin)
		}
		if tc.site != "" {
			req.Header.Set("Sec-Fetch-Site", tc.site)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		if w.Code != tc.want {
			t.Error(tc, w.Code)
		}
	}
	check(t, r, "DELETE", collection+"/"+uuid.NewString(), []byte("x"), 413)
}

func TestFragmentRecovery(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	data := []byte("synthetic evidence")
	m := synthetic(data)
	path := collection + "/" + m.ID.String()
	part := path + "/" + m.Artifacts[0].Path()
	check(t, r, "POST", collection, encode(t, m), 200)
	for i := range 8 {
		check(t, r, "PUT", fmt.Sprintf("%s?offset=%d", part, i), data[i:i+1], 200)
	}
	if err := r.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(m.ID[:])
		if b.Stats().KeyN != 2 {
			t.Error("tiny requests did not coalesce")
		}
		return b.Delete(chunkKey(m.Artifacts[0].ID, 0))
	}); err != nil {
		t.Fatal(err)
	}
	check(t, r, "PUT", part+"?offset=8", data[8:], 422)
	check(t, r, "PUT", part+"?offset=0", data, 200)
	if !bytes.Equal(check(t, r, "GET", part, nil, 200), data) {
		t.Fatal("incorrect recovered bytes")
	}
}

func TestLegacySchemaRetry(t *testing.T) {
	r := openTest(t, filepath.Join(t.TempDir(), "test.db"))
	m := legacy.NewDraft("message").Manifest
	older := []byte(fmt.Sprintf(`{"ufb":"%s","id":"%s","message":"message","artifacts":[]}`, legacy.Version, m.ID))
	if !bytes.Equal(LocalManifest(m), older) {
		t.Fatal("local fingerprint encoding changed")
	}
	current := encode(t, m)
	if !bytes.Contains(current, []byte(`"$schema":"`+legacy.ManifestSchema+`"`)) || bytes.Contains(current, []byte(`"ufb":`)) {
		t.Fatal("missing canonical schema")
	}
	receipt := check(t, r, "POST", collection, older, 200)
	if !bytes.Equal(receipt, check(t, r, "POST", collection, current, 200)) {
		t.Fatal("receipt changed on retry")
	}
	for _, key := range []string{`"$schema":null,`, `"$schema":"` + legacy.ManifestSchema + `",`} {
		check(t, r, "POST", collection, []byte("{"+key+string(older[1:])), 422)
	}
	check(t, r, "POST", collection, bytes.Replace(current, []byte(legacy.ManifestSchema), []byte(legacy.FeedbackSchema), 1), 422)
	m.Message = "changed"
	check(t, r, "POST", collection, encode(t, m), 409)
}
