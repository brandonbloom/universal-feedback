package legacy

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// DestinationSchema identifies the supported destination descriptor.
const DestinationSchema = "https://brandonbloom.github.io/universal-feedback/spec/" + Version + "/destination.schema.json"

const maxDescriptorBytes = 32 << 10

// DiscoverSendChecks explicitly fetches public rules from Origin without using
// the delivery client's authentication, cookies or redirect policy.
func (c Client) DiscoverSendChecks(ctx context.Context) ([]SendCheck, error) {
	if err := c.validateOrigin(); err != nil {
		return nil, err
	}
	url := strings.TrimSuffix(c.Origin, "/") + "/.well-known/ufb.json"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	client := http.Client{
		Timeout:       10 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	res, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, StatusError(res.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, maxDescriptorBytes+1))
	if err != nil {
		return nil, err
	}
	return ParseSendChecks(data)
}

// ParseSendChecks extracts optional rules from a destination descriptor.
// It neither resolves nor approves delivery endpoints.
func ParseSendChecks(data []byte) ([]SendCheck, error) {
	if len(data) > maxDescriptorBytes {
		return nil, errors.New("oversized destination descriptor")
	}
	var doc map[string]json.RawMessage
	var schema string
	if !utf8.Valid(data) || json.Unmarshal(data, &doc) != nil || json.Unmarshal(doc["$schema"], &schema) != nil || schema != DestinationSchema {
		return nil, errors.New("invalid or unsupported destination descriptor")
	}
	var entries []json.RawMessage
	if json.Unmarshal(doc["sendChecks"], &entries) != nil || len(entries) > maxSendChecks {
		return nil, nil
	}
	var checks []SendCheck
	for _, raw := range entries {
		if c, ok := parseSendCheck(raw); ok {
			checks = append(checks, c)
		}
	}
	return validSendChecks(checks), nil
}

func parseSendCheck(raw []byte) (SendCheck, bool) {
	// Struct decoding would accept case variants and ignore unknown keys.
	var c SendCheck
	if !pairedSurrogates(raw) {
		return c, false
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	if token, _ := dec.Token(); token != json.Delim('{') {
		return c, false
	}
	for dec.More() {
		key, _ := dec.Token()
		var value string
		if dec.Decode(&value) != nil || value == "" {
			return c, false
		}
		var field *string
		switch key {
		case "id":
			field = &c.ID
		case "ifMissing":
			field = &c.IfMissing
		case "message":
			field = &c.Message
		case "whenContains":
			field = &c.WhenContains
		default:
			return c, false
		}
		if *field != "" {
			return c, false
		}
		*field = value
	}
	return c, true
}

// encoding/json silently replaces lone escaped surrogates with U+FFFD.
// The input is already syntactically valid JSON, so each escape is complete.
func pairedSurrogates(raw []byte) bool {
	for {
		_, escape, ok := bytes.Cut(raw, []byte{'\\'})
		if !ok {
			return true
		}
		if escape[0] != 'u' {
			raw = escape[1:]
			continue
		}
		code, _ := strconv.ParseUint(string(escape[1:5]), 16, 16)
		raw = escape[5:]
		if code < 0xd800 || code > 0xdfff {
			continue
		}
		if code >= 0xdc00 || !bytes.HasPrefix(raw, []byte(`\u`)) {
			return false
		}
		low, _ := strconv.ParseUint(string(raw[2:6]), 16, 16)
		if low < 0xdc00 || low > 0xdfff {
			return false
		}
		raw = raw[6:]
	}
}
