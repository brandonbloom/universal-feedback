package ufb

import (
	"bytes"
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
