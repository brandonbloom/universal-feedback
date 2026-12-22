package receiver

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

func TestDelivery(t *testing.T) {
	dir := t.TempDir()
	start := func() (*Receiver, *httptest.Server) {
		r, err := Open(filepath.Join(dir, "test.db"), nil)
		if err != nil {
			t.Fatal(err)
		}
		return r, httptest.NewServer(r)
	}
	r, s := start()
	ctx := context.Background()
	c := legacy.Client{Origin: s.URL}
	caps, err := c.Capabilities(ctx)
	if err != nil || caps.Version != legacy.Version || caps.ChunkBytes != legacy.ChunkSize {
		t.Fatal(caps, err)
	}
	d := legacy.NewDraft("report")
	data := bytes.Repeat([]byte("!"), legacy.ChunkSize+2)
	copy(data, "token=synthetic ")
	if err := d.Attach("sample.txt", "text/plain", "file", data); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "test.ufb")
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	if err = d.WriteToZIP(f); err != nil {
		t.Fatal(err)
	}
	f.Close()
	b, err := legacy.OpenBundle(path)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	m := b.Manifest()
	receipt, err := c.Submit(ctx, m)
	if err != nil {
		t.Fatal(err)
	}
	route := "/ufb/submissions/" + m.ID.String()
	part := route + "/" + m.Artifacts[0].Path()
	request := func(method string, path string, data []byte, want int) []byte {
		t.Helper()
		req, err := http.NewRequest(method, s.URL+path, bytes.NewReader(data))
		if err != nil {
			t.Fatal(err)
		}
		res, err := s.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		if res.StatusCode != want {
			t.Fatalf("%s %s: got %d, want %d", method, path, res.StatusCode, want)
		}
		raw, err := io.ReadAll(res.Body)
		if err != nil {
			t.Fatal(err)
		}
		return raw
	}
	request("PUT", part+"?offset=0", data, 413)
	request("PUT", part+"?offset=0", data[:3], 200)
	request("GET", part, nil, 409)
	request("PUT", part+"?offset=0", data[:3], 409)
	request("PUT", part+"?offset=3", data[:len(data)-3], 422)
	request("PUT", part+"?offset=0", data[:3], 200)
	s.Close()
	r.Close()
	r, s = start()
	defer r.Close()
	defer s.Close()
	c.Origin = s.URL
	if got, err := c.Submit(ctx, m); err != nil || got != receipt {
		t.Fatal(got, err)
	}
	if err = c.Resume(ctx, b); err != nil {
		t.Fatal(err)
	}
	if err = c.Resume(ctx, b); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(request("GET", part, nil, 200), data) {
		t.Fatal("download mismatch")
	}
	n := legacy.Note{ID: uuid.New(), Message: "update"}
	for range 2 {
		if err = c.Append(ctx, m.ID, n); err != nil {
			t.Fatal(err)
		}
	}
	items, err := c.History(ctx)
	if err != nil || len(items) != 1 || len(items[0].Notes) != 1 {
		t.Fatal(items, err)
	}
	if err = r.db.View(func(tx *bolt.Tx) error {
		v, err := load(tx.Bucket(m.ID[:]))
		if len(v.Review.Flags) != 1 || v.Review.Flags[0] != "credential" {
			t.Error(v.Review)
		}
		return err
	}); err != nil {
		t.Fatal(err)
	}
	m.Message = "different"
	if _, err = c.Submit(ctx, m); err == nil {
		t.Fatal("accepted changed content")
	}
	request("DELETE", route, nil, 204)
	request("GET", route, nil, 410)
	request("GET", part, nil, 410)
	if _, err = c.Submit(ctx, m); err == nil {
		t.Fatal("restored erased report")
	}
}
