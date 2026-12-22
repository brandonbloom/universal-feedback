package legacy

import (
	"bytes"
	"errors"
	"io/fs"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"
)

// Screening reports categories only. Unchecked files still need human review.
type Screening struct {
	Flags     []string `json:"flags"`
	Unchecked int      `json:"uncheckedFiles"`
}

var patterns = map[string]*regexp.Regexp{
	"credential":    regexp.MustCompile(`(?i)\b(password|token|secret|api[_-]?key)\b["'\s]*[:=]\s*[^\s,}]+`),
	"authorization": regexp.MustCompile(`(?i)\b(bearer|basic)\s+[\w.+/=-]{6,}`),
	"private-key":   regexp.MustCompile(`-----BEGIN [A-Z ]*PRIVATE KEY-----`),
	"email":         regexp.MustCompile(`[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}`),
	"known-token":   regexp.MustCompile(`(gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,}`),
}

// ScanText adds findings without retaining the input or matched values.
func (s *Screening) ScanText(data []byte) {
	for name, re := range patterns {
		if !slices.Contains(s.Flags, name) && re.Match(data) {
			s.Flags = append(s.Flags, name)
		}
	}
	slices.Sort(s.Flags)
}

// CanScan reports whether the plain-text rules cover this file's encoding.
func CanScan(a Artifact, data []byte) bool {
	return (strings.HasPrefix(a.MediaType, "text/") || a.MediaType == "application/json" || strings.HasSuffix(a.MediaType, "+json")) && utf8.Valid(data) && !bytes.Contains(data, []byte{0})
}

// ScanFile screens supported text files and counts unsupported payloads.
func (s *Screening) ScanFile(a Artifact, data []byte) {
	if !CanScan(a, data) {
		s.Unchecked++
		return
	}
	s.ScanText(data)
}

// PrivacyCheck describes one screening result without names or matched values.
// Index is one-based within attachments or notes and zero for the manifest.
type PrivacyCheck struct {
	Location string   `json:"location"`
	Index    int      `json:"index,omitempty"`
	Status   string   `json:"status"`
	Flags    []string `json:"flags"`
}

// Review screens a draft locally before export or submission.
func (d *Draft) Review() ([]PrivacyCheck, error) {
	return review(d.Manifest, func(a Artifact) ([]byte, error) { return d.Parts[a.ID], nil })
}

// Review screens a verified archive locally without contacting a receiver.
func (b *Bundle) Review() ([]PrivacyCheck, error) {
	if b.isClosed() {
		return nil, fs.ErrClosed
	}
	return review(b.manifest, func(a Artifact) ([]byte, error) { return fs.ReadFile(b, a.Path()) })
}

func review(m Manifest, read func(Artifact) ([]byte, error)) ([]PrivacyCheck, error) {
	if err := m.Validate(); err != nil {
		return nil, err
	}
	metadata := Screening{Flags: []string{}}
	for _, value := range []string{m.Message, m.Subject, m.ReportingApp, m.ReportingAppVersion, m.App, m.Component, m.TraceID} {
		metadata.ScanText([]byte(value))
	}
	checks := make([]PrivacyCheck, 1, len(m.Artifacts)+1)
	for i, a := range m.Artifacts {
		for _, value := range []string{a.Name, a.Source, a.Profile, a.MediaType} {
			metadata.ScanText([]byte(value))
		}
		data, err := read(a)
		if err != nil {
			return nil, err
		}
		if int64(len(data)) != a.Size || checksum(data) != a.SHA256 {
			return nil, errors.New("evidence changed")
		}
		scan := Screening{Flags: []string{}}
		scan.ScanFile(a, data)
		status := "screened"
		if scan.Unchecked != 0 {
			status = "unchecked"
		}
		checks = append(checks, PrivacyCheck{
			Location: "attachment",
			Index:    i + 1,
			Status:   status,
			Flags:    scan.Flags,
		})
	}
	checks[0] = PrivacyCheck{
		Location: "manifest",
		Status:   "screened",
		Flags:    metadata.Flags,
	}
	return checks, nil
}
