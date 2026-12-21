package main

import (
	"strings"
	"testing"

	ufb "github.com/brandonbloom/universal-feedback"
)

func TestBundleFilename(t *testing.T) {
	manifest := ufb.NewDraft("Never use this private note").Manifest
	prefix := strings.Repeat("x", 47)
	for title, want := range map[string]string{
		"../../Sort / Reset: 42!": "sort-reset-42.ufb",
		prefix + " remaining":     prefix + ".ufb",
		"":                        manifest.ID.String() + ".ufb",
		"📷":                       manifest.ID.String() + ".ufb",
		"cOm1":                    manifest.ID.String() + ".ufb",
		"LPT9":                    manifest.ID.String() + ".ufb",
		"NUL":                     manifest.ID.String() + ".ufb",
	} {
		manifest.Title = title
		if got := bundleFilename(manifest); got != want {
			t.Errorf("title %q: got %q, want %q", title, got, want)
		}
	}
}
