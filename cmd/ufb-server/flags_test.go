package main

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestFlagStyles(t *testing.T) {
	dir := t.TempDir()
	for i, args := range [][]string{
		{"--message", "Slow", "--field", "colors=red, blue", "--field", "size=2"},
		{"-message", "Slow", "-field", "colors=red, blue", "-field=size=2"}, // Installed login jobs use one dash.
	} {
		path := filepath.Join(dir, string(rune('a'+i))+".ufb")
		// Flags can follow the arguments.
		if err := run(append([]string{"pack", path}, args...)); err != nil {
			t.Fatal(err)
		}
		if r := open(t, path); r.Message != "Slow" || r.Field("colors") != "red, blue" || r.Field("size") != "2" {
			t.Error(r.Message, r.Fields)
		}
	}
	for want, args := range map[string][]string{
		"unknown flag --mesage":              {"pack", "--mesage", "x"},
		`unknown command "sned"`:             {"sned"},
		"see ufb-server tracker read --help": {"tracker", "read", "x"},
		"expected REPORT PATH":               {"cat", "x"},
	} {
		if err := run(args); err == nil || !strings.Contains(err.Error(), want) {
			t.Error(args, err)
		}
	}
}
