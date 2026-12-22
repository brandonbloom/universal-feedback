// Package legacy reads and sends the 2026.12.20 format. Delete it once the local
// inbox, the operator queue and the private tracker use the new spec.
package legacy

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strings"
	"unicode/utf8"

	"github.com/google/uuid"
)

// Protocol limits are independent of the SDK version.
const (
	Version        = "2026.12.20"
	schemaPrefix   = "https://brandonbloom.github.io/universal-feedback/spec/" + Version + "/"
	ManifestSchema = schemaPrefix + "manifest.schema.json"
	FeedbackSchema = schemaPrefix + "feedback.schema.json"
	ChunkSize      = 1 << 20
	MaxBytes       = 128 * ChunkSize
	MaxManifest    = 128 << 10
	MaxMessage     = 16_384
	// MaxMarkdown budgets two CRLF fences, front matter and a UTF-8 message.
	MaxMarkdown = 10 + MaxManifest + utf8.UTFMax*MaxMessage
	MaxFiles    = 16
)

// Manifest describes a report independently of transfer state.
type Manifest struct {
	Version             string     `json:"$schema,omitempty"`
	ID                  uuid.UUID  `json:"id"`
	Message             string     `json:"message,omitempty"`
	Subject             string     `json:"subject,omitempty"`
	SubjectSource       string     `json:"subjectSource,omitempty"`
	ReportingApp        string     `json:"reportingApp,omitempty"`
	ReportingAppVersion string     `json:"reportingAppVersion,omitempty"`
	App                 string     `json:"app,omitempty"`
	Component           string     `json:"component,omitempty"`
	TraceID             string     `json:"traceId,omitempty"`
	Artifacts           []Artifact `json:"artifacts"`
}

// Artifact describes one immutable payload. Name is only a display label.
type Artifact struct {
	ID        uuid.UUID `json:"id"`
	Name      string    `json:"name"`
	MediaType string    `json:"mediaType"`
	Size      int64     `json:"size"`
	SHA256    string    `json:"sha256"`
	Profile   string    `json:"profile"`
	Source    string    `json:"source,omitempty"`
}

// Path returns the portable archive path.
func (a Artifact) Path() string { return "artifacts/" + a.ID.String() }

// Receipt acknowledges a manifest even when uploads remain pending.
type Receipt struct {
	ID       uuid.UUID `json:"id"`
	Received string    `json:"received"`
}

// Transfer records the next expected byte offset.
type Transfer struct {
	ID       uuid.UUID `json:"id"`
	Offset   int64     `json:"offset"`
	Complete bool      `json:"complete"`
}

// Note is a retryable follow-up message.
type Note struct {
	ID      uuid.UUID `json:"id"`
	Message string    `json:"message"`
}

// Submission is the receiver's view of a report.
type Submission struct {
	Receipt
	Manifest  Manifest   `json:"manifest"`
	Transfers []Transfer `json:"transfers"`
	Notes     []Note     `json:"notes"`
}

var (
	media  = regexp.MustCompile(`^[a-z0-9.+-]+/[a-z0-9.+-]+$`)
	digest = regexp.MustCompile(`^[a-f0-9]{64}$`)
	trace  = regexp.MustCompile(`^[a-f0-9]{32}$`)
)

func valid(s string, limit int) bool {
	return utf8.ValidString(s) && strings.TrimSpace(s) != "" && utf8.RuneCountInString(s) <= limit
}

func validLine(s string) bool {
	return valid(s, 120) && !strings.ContainsAny(s, "\r\n")
}

// Validate checks the draft limits and inventory without reading the evidence.
func (m Manifest) Validate() error {
	if m.Version != Version || m.ID == uuid.Nil || len(m.Artifacts) > MaxFiles {
		return errors.New("invalid draft, ID or file count")
	}
	if (m.Message != "" || len(m.Artifacts) == 0) && !valid(m.Message, MaxMessage) {
		return errors.New("expected a message or evidence")
	}
	if m.Subject != "" && !validLine(m.Subject) {
		return errors.New("invalid report subject")
	}
	if m.SubjectSource != "" && (m.SubjectSource != "generated" || m.Subject == "") {
		return errors.New("invalid subject source")
	}
	if (m.ReportingApp != "" || m.ReportingAppVersion != "") && (!validLine(m.ReportingApp) || !validLine(m.ReportingAppVersion)) {
		return errors.New("expected reporting app and version as single lines of 1–120 characters each")
	}
	if (m.App != "" && !valid(m.App, 128)) || (m.Component != "" && !valid(m.Component, 128)) || (m.TraceID != "" && !trace.MatchString(m.TraceID)) {
		return errors.New("invalid context")
	}
	seen := map[uuid.UUID]bool{}
	var total int64
	for _, a := range m.Artifacts {
		if a.ID == uuid.Nil || seen[a.ID] || !valid(a.Name, 128) || !valid(a.Profile, 128) || (a.Source != "" && !valid(a.Source, 128)) || !media.MatchString(a.MediaType) || len(a.MediaType) > 128 || !digest.MatchString(a.SHA256) || a.Size <= 0 || a.Size > MaxBytes-total {
			return fmt.Errorf("invalid artifact %s", a.ID)
		}
		total += a.Size
		seen[a.ID] = true
	}
	return nil
}

// Reject ambiguous keys before decoding into structs, whose JSON matching
// would otherwise accept case variants and overwrite duplicates.
func fields(data []byte, allowed ...string) (map[string]json.RawMessage, error) {
	d := json.NewDecoder(bytes.NewReader(data))
	if tok, err := d.Token(); err != nil || tok != json.Delim('{') {
		return nil, errors.New("expected object")
	}
	result := map[string]json.RawMessage{}
	for d.More() {
		k, err := d.Token()
		if err != nil {
			return nil, err
		}
		name, ok := k.(string)
		if !ok || result[name] != nil {
			return nil, errors.New("invalid or duplicate key")
		}
		known := false
		for _, field := range allowed {
			if field == name {
				known = true
				break
			}
		}
		if !known {
			return nil, errors.New("unknown field")
		}
		var raw json.RawMessage
		if err := d.Decode(&raw); err != nil {
			return nil, err
		}
		if string(raw) == `""` {
			return nil, errors.New("empty string")
		}
		result[name] = raw
	}
	if _, err := d.Token(); err != nil {
		return nil, err
	}
	if _, err := d.Token(); err != io.EOF {
		return nil, errors.New("trailing data")
	}
	return result, nil
}

// MarshalJSON writes the combined manifest schema while keeping Version as a
// date for SDK callers. An erased receiver record has a zero manifest.
func (m Manifest) MarshalJSON() ([]byte, error) {
	type wire Manifest
	if m.Version != "" {
		if m.Version != Version {
			return nil, errors.New("unknown manifest version")
		}
		m.Version = ManifestSchema
	}
	return json.Marshal(wire(m))
}

// UnmarshalJSON also accepts older stored submissions. A receiver tombstone
// can contain a zero manifest, so full validation belongs in ParseManifest.
func (m *Manifest) UnmarshalJSON(data []byte) error {
	type wire Manifest
	var input map[string]json.RawMessage
	if err := json.Unmarshal(data, &input); err != nil {
		return err
	}
	if raw, ok := input["$schema"]; ok {
		var schema string
		if input["ufb"] != nil || json.Unmarshal(raw, &schema) != nil || schema != ManifestSchema {
			return errors.New("invalid or conflicting manifest schema")
		}
		input["$schema"], _ = json.Marshal(Version)
	} else if legacy, ok := input["ufb"]; ok {
		input["$schema"] = legacy
		delete(input, "ufb")
	}
	if input["title"] != nil || input["titleSource"] != nil {
		if input["subject"] != nil || input["subjectSource"] != nil {
			return errors.New("mixed title and subject fields")
		}
		for old, key := range map[string]string{"title": "subject", "titleSource": "subjectSource"} {
			if raw := input[old]; raw != nil {
				input[key] = raw
				delete(input, old)
			}
		}
	}
	data, err := json.Marshal(input)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, (*wire)(m))
}

// ParseManifest validates and normalizes a JSON declaration.
func ParseManifest(data []byte) (Manifest, error) {
	var m Manifest
	if len(data) > MaxManifest || !utf8.Valid(data) {
		return m, errors.New("invalid manifest encoding or size")
	}
	obj, err := fields(data, "$schema", "ufb", "id", "message", "subject", "subjectSource", "title", "titleSource", "reportingApp", "reportingAppVersion", "app", "component", "traceId", "artifacts")
	if err != nil {
		return m, err
	}
	if err = json.Unmarshal(data, &m); err != nil {
		return m, err
	}
	if string(obj["reportingApp"]) == "null" || string(obj["reportingAppVersion"]) == "null" {
		return m, errors.New("null reporting app or version")
	}
	var records []json.RawMessage
	if raw := obj["artifacts"]; raw != nil {
		if err = json.Unmarshal(raw, &records); err != nil || records == nil {
			return m, errors.New("expected artifacts array")
		}
	}
	if m.Artifacts == nil {
		m.Artifacts = []Artifact{}
	}
	for i, raw := range records {
		f, err := fields(raw, "id", "name", "size", "mediaType", "sha256", "profile", "source")
		if err != nil {
			return m, err
		}
		if f["profile"] == nil {
			m.Artifacts[i].Profile = "file"
		}
	}
	return m, m.Validate()
}

// ParseNote validates a follow-up before appending it.
func ParseNote(data []byte) (Note, error) {
	var n Note
	if _, err := fields(data, "id", "message"); err != nil {
		return n, err
	}
	if !utf8.Valid(data) || json.Unmarshal(data, &n) != nil || n.ID == uuid.Nil || !valid(n.Message, 16384) {
		return n, errors.New("invalid note")
	}
	return n, nil
}
