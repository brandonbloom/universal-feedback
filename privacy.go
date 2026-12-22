package ufb

import (
	"bytes"
	"io"
	"maps"
	"regexp"
	"slices"
	"unicode/utf8"
)

var patterns = map[string]*regexp.Regexp{
	"credential":    regexp.MustCompile(`(?i)\b(password|token|secret|api[_-]?key)\b["'\s]*[:=]\s*[^\s,}]+`),
	"authorization": regexp.MustCompile(`(?i)\b(bearer|basic)\s+[\w.+/=-]{6,}`),
	"private-key":   regexp.MustCompile(`-----BEGIN [A-Z ]*PRIVATE KEY-----`),
	"email":         regexp.MustCompile(`[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}`),
	"known-token":   regexp.MustCompile(`(gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,}`),
}

// ScanText names the kinds of private data that text seems to hold, such as
// "email" or "credential". It misses plenty, so an empty answer proves nothing.
func ScanText(data []byte) []string {
	found := []string{}
	for _, name := range slices.Sorted(maps.Keys(patterns)) {
		if patterns[name].Match(data) {
			found = append(found, name)
		}
	}
	return found
}

// Screening is what a quick look for private data found in a report.
type Screening struct {
	// Flags are the kinds of private data found, by file.
	Flags map[string][]string `json:"flags"`
	// Unchecked are files that only a person can check.
	Unchecked []string `json:"unchecked"`
}

// Screen looks for private data on this device.
func (r *Report) Screen() (Screening, error) {
	result := Screening{Flags: map[string][]string{}, Unchecked: []string{}}
	scan := func(name string, data []byte) {
		if found := ScanText(append([]byte(name+"\n"), data...)); len(found) > 0 {
			result.Flags[name] = found
		}
	}
	scan(MarkdownName, r.Markdown)
	for _, name := range r.Paths() {
		data, ok, err := r.Text(name)
		if err != nil {
			return result, err
		}
		if !ok {
			result.Unchecked = append(result.Unchecked, name)
		}
		scan(name, data)
	}
	return result, nil
}

// Text reads a file if it holds plain text.
func (r *Report) Text(name string) ([]byte, bool, error) {
	f, err := r.Open(name)
	if err != nil {
		return nil, false, err
	}
	defer f.Close()
	data, err := io.ReadAll(f)
	if err != nil || !utf8.Valid(data) || bytes.IndexByte(data, 0) >= 0 {
		return nil, false, err
	}
	return data, true, nil
}
