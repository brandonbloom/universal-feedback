package legacy

import (
	"strings"
	"unicode/utf8"
)

// SendCheck suggests missing evidence. An empty WhenContains matches every message.
type SendCheck struct {
	ID           string `json:"id"`
	IfMissing    string `json:"ifMissing"`
	Message      string `json:"message"`
	WhenContains string `json:"whenContains,omitempty"`
}

// SendFinding identifies a matching advisory and whether it came from the destination.
type SendFinding struct {
	Check      SendCheck
	Discovered bool
}

// SendChecks keeps application rules independent of destination rules.
type SendChecks struct {
	Local      []SendCheck
	Discovered []SendCheck
}

// Evaluate checks manifest metadata locally, preserving source and rule order.
func (checks SendChecks) Evaluate(m Manifest) []SendFinding {
	present := map[string]bool{
		"message": strings.TrimSpace(m.Message) != "",
		"file":    len(m.Artifacts) > 0,
	}
	for _, a := range m.Artifacts {
		kind, _, ok := strings.Cut(lowerASCII(a.MediaType), "/")
		if ok && (kind == "image" || kind == "video") {
			present[kind] = true
		}
	}
	message := lowerASCII(m.Message)
	var findings []SendFinding
	for i, source := range [][]SendCheck{checks.Local, checks.Discovered} {
		for _, check := range validSendChecks(source) {
			if !present[check.IfMissing] && strings.Contains(message, lowerASCII(check.WhenContains)) {
				findings = append(findings, SendFinding{Check: check, Discovered: i == 1})
			}
		}
	}
	return findings
}

func lowerASCII(s string) string {
	return strings.Map(func(r rune) rune {
		if r >= 'A' && r <= 'Z' {
			return r + 'a' - 'A'
		}
		return r
	}, s)
}

const maxSendChecks = 16

func validSendChecks(source []SendCheck) []SendCheck {
	if len(source) > maxSendChecks {
		return nil
	}
	seen := make(map[string]bool)
	var out []SendCheck
	for _, c := range source {
		if !c.valid() || seen[c.ID] {
			continue
		}
		seen[c.ID] = true
		out = append(out, c)
	}
	return out
}

func (c SendCheck) valid() bool {
	if len(c.ID) == 0 || len(c.ID) > 48 {
		return false
	}
	for i, r := range c.ID {
		if r >= 'a' && r <= 'z' || i > 0 && (r == '-' || r >= '0' && r <= '9') {
			continue
		}
		return false
	}
	switch c.IfMissing {
	case "message", "file", "image", "video":
		return checkLine(c.Message, 200) && (c.WhenContains == "" || checkLine(c.WhenContains, 64))
	default:
		return false
	}
}

func checkLine(s string, limit int) bool {
	if len(s) > limit*utf8.UTFMax || !valid(s, limit) {
		return false
	}
	for _, r := range s {
		if r < 32 || r == 127 || r == '\u0085' || r == '\u2028' || r == '\u2029' {
			return false
		}
	}
	return true
}
