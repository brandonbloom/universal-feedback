package receiver

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/brandonbloom/universal-feedback/sink"
)

// EnableLocalSender assumes a single trusted local user for the development
// docs and Studio. Call before serving and after setting Feedback. A local process can forge browser headers.
func (r *Receiver) EnableLocalSender(dir string) error {
	info, err := os.Lstat(dir)
	if err != nil || !filepath.IsAbs(dir) || !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return errors.New("local sender requires a private absolute directory")
	}
	r.localSender = dir
	if r.Feedback != nil {
		r.Feedback.Added = func(req *http.Request, stored *sink.Stored) {
			if localBrowser(req) {
				r.recordProof(stored.ID, ReportProof(stored.ID, stored.Received, stored.Files))
			}
		}
	}
	return nil
}

// ReportProof binds a private queue entry to one stored report. files are the
// SHA-256 of what came with it, by path.
func ReportProof(id string, received time.Time, files map[string]string) string {
	raw, _ := json.Marshal([]any{id, received.UTC().Format(time.RFC3339Nano), files})
	return fmt.Sprintf("%x", sha256.Sum256(raw))
}

func localBrowser(req *http.Request) bool {
	const host = "127.0.0.1:57704"
	addr, ok := req.Context().Value(http.LocalAddrContextKey).(*net.TCPAddr)
	if !ok || addr.String() != host || req.Host != host || req.Method != "POST" || req.URL.RequestURI() != req.URL.Path {
		return false
	}
	h := req.Header
	for _, key := range []string{"Origin", "Sec-Fetch-Mode", "Sec-Fetch-Dest", "Sec-Fetch-Site"} {
		if len(h.Values(key)) != 1 {
			return false
		}
	}
	if h.Get("Sec-Fetch-Mode") != "cors" || h.Get("Sec-Fetch-Dest") != "empty" {
		return false
	}
	switch h.Get("Origin") {
	case "http://" + host:
		return h.Get("Sec-Fetch-Site") == "same-origin" && (req.URL.Path == "/feedback" || req.URL.Path == "/ufb/submissions" || req.URL.Path == "/ufb/form")
	case "http://127.0.0.1:8787", "http://localhost:8787":
		return req.URL.Path == "/feedback" || req.URL.Path == "/ufb/form" && allowDocs(req)
	}
	return false
}

// LocalManifest preserves the date-key encoding of existing local sender
// proofs and queue revisions independently of the public wire format.
func LocalManifest(m legacy.Manifest) json.RawMessage {
	type fields legacy.Manifest
	date := m.Version
	m.Version = ""
	raw, _ := json.Marshal(struct {
		Version string `json:"ufb"`
		fields
	}{
		Version: date,
		fields:  fields(m),
	})
	return raw
}

// LocalSenderProof binds a private queue entry to one receipt and declaration.
// The digest has no authority outside the operator's directory.
func LocalSenderProof(receipt legacy.Receipt, m legacy.Manifest) string {
	raw, _ := json.Marshal([]any{receipt, LocalManifest(m)})
	return fmt.Sprintf("%x", sha256.Sum256(raw))
}

func (r *Receiver) recordLocalSender(receipt legacy.Receipt, m legacy.Manifest) {
	r.recordProof(receipt.ID.String(), LocalSenderProof(receipt, m))
}

func (r *Receiver) recordProof(id, proof string) {
	path := filepath.Join(r.localSender, id+".dev")
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err == nil {
		_, err = f.WriteString(proof)
		err = errors.Join(err, f.Close())
	}
	if err != nil {
		// Delivery has already committed. Leave the report for manual verification.
		log.Print("local sender record unavailable, review report manually")
	}
}
