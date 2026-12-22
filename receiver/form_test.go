package receiver

import (
	"bytes"
	"context"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"path/filepath"
	"testing"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
)

func TestFormUpload(t *testing.T) {
	r, err := Open(filepath.Join(t.TempDir(), "form.db"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	server := httptest.NewServer(r)
	defer server.Close()
	client := legacy.Client{Origin: server.URL}
	ctx := context.Background()
	send := func(key, message, file string, want int, fields ...string) legacy.Receipt {
		t.Helper()
		var buf bytes.Buffer
		w := multipart.NewWriter(&buf)
		for i := 0; i < len(fields); i += 2 {
			if err := w.WriteField(fields[i], fields[i+1]); err != nil {
				t.Fatal(err)
			}
		}
		if message != "" {
			if err := w.WriteField("message", message); err != nil {
				t.Fatal(err)
			}
		}
		if file != "" {
			p, err := w.CreatePart(textproto.MIMEHeader{"Content-Disposition": {`form-data; name="file"; filename="sample.txt"`}, "Content-Type": {"text/plain"}})
			if err != nil {
				t.Fatal(err)
			}
			if _, err := p.Write([]byte(file)); err != nil {
				t.Fatal(err)
			}
		}
		if err := w.Close(); err != nil {
			t.Fatal(err)
		}
		req, err := http.NewRequest("POST", server.URL+"/ufb/form", &buf)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Content-Type", w.FormDataContentType())
		if key != "" {
			req.Header.Set("Idempotency-Key", key)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		if res.StatusCode != want {
			t.Fatalf("got %d, want %d", res.StatusCode, want)
		}
		var receipt legacy.Receipt
		if want == 200 {
			if err := json.NewDecoder(res.Body).Decode(&receipt); err != nil {
				t.Fatal(err)
			}
		}
		return receipt
	}
	send("", "", "", 422)
	send("invalid", "hello", "", 422)
	key := uuid.NewString()
	receipt := send(key, "", "sample@example.org", 200)
	if receipt.ID.String() != key || send(key, "", "sample@example.org", 200) != receipt {
		t.Fatal("retry changed receipt")
	}
	send(key, "", "changed", 409)
	s, err := client.Read(ctx, receipt.ID)
	if err != nil || len(s.Transfers) != 1 || !s.Transfers[0].Complete {
		t.Fatal(s, err)
	}
	checks, err := client.Privacy(ctx, receipt.ID)
	if err != nil || len(checks) != 2 || len(checks[1].Flags) == 0 {
		t.Fatal(checks, err)
	}
	send("", "text only", "", 422, "reportingApp", "Desk")
	send("", "text only", "", 422, "reportingApp", "", "reportingAppVersion", "")
	text := send("", "text only", "", 200, "app", "Player", "reportingApp", "Desk", "reportingAppVersion", "1.2")
	report, err := client.Read(ctx, text.ID)
	if err != nil || report.Manifest.App != "Player" || report.Manifest.ReportingApp != "Desk" || report.Manifest.ReportingAppVersion != "1.2" {
		t.Fatal("form reporting context lost", err)
	}
	legacyKey := uuid.NewString()
	legacy := send(legacyKey, "retry", "", 200, "title", "Hello", "titleSource", "generated")
	if send(legacyKey, "retry", "", 200, "subject", "Hello", "subjectSource", "generated") != legacy {
		t.Fatal("subject migration changed receipt")
	}
	send(legacyKey, "retry", "", 409, "subject", "Different")
	send("", "mixed", "", 422, "title", "Hello", "subject", "Hello")
	send("", "mixed", "", 422, "subject", "Hello", "titleSource", "generated")
	send("", "mixed", "", 422, "subjectSource", "generated", "title", "Hello")
	history, err := client.History(ctx)
	if err != nil || len(history) != 3 {
		t.Fatal(history, err)
	}
}
