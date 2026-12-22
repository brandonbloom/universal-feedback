package legacy

import (
	"bytes"
	"errors"
	"unicode/utf8"
)

// ParseMarkdown validates a feedback.md declaration without opening files or
// fetching links. The exact text after the closing fence becomes the message.
// Supply declared artifact bytes in Draft.Parts before calling Draft.WriteToZIP.
func ParseMarkdown(data []byte) (Manifest, error) {
	if len(data) > MaxMarkdown || !utf8.Valid(data) || bytes.IndexByte(data, 0) >= 0 {
		return Manifest{}, errors.New("invalid Markdown encoding or size")
	}
	line, header, found := bytes.Cut(data, []byte("\n"))
	if !found || string(bytes.TrimSuffix(line, []byte("\r"))) != "---" {
		return Manifest{}, errors.New("expected opening --- line")
	}
	for rest := header; len(rest) > 0; {
		line, body, newline := bytes.Cut(rest, []byte("\n"))
		if newline {
			line = bytes.TrimSuffix(line, []byte("\r"))
		}
		if string(line) == "---" {
			message := string(body)
			m, err := parseYAMLWithBody(header[:len(header)-len(rest)], &message)
			if err != nil {
				return Manifest{}, err
			}
			// Escaping the body for ZIP may increase its encoded size.
			if _, err := EncodeManifest(m); err != nil {
				return Manifest{}, err
			}
			return m, nil
		}
		rest = body
	}
	return Manifest{}, errors.New("expected closing --- line")
}
