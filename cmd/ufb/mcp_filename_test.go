package main

import (
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func TestBundleFilename(t *testing.T) {
	manifest := ufb.NewDraft("Never use this private note").Manifest
	prefix := strings.Repeat("x", 47)
	for subject, want := range map[string]string{
		"../../Sort / Reset: 42!": "sort-reset-42.ufb",
		prefix + " remaining":     prefix + ".ufb",
		"":                        manifest.ID.String() + ".ufb",
		"📷":                       manifest.ID.String() + ".ufb",
		"cOm1":                    manifest.ID.String() + ".ufb",
		"LPT9":                    manifest.ID.String() + ".ufb",
		"NUL":                     manifest.ID.String() + ".ufb",
	} {
		manifest.Subject = subject
		if got := bundleFilename(manifest); got != want {
			t.Errorf("subject %q: got %q, want %q", subject, got, want)
		}
	}
}
