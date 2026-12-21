package main

import "testing"

func TestDocsFeedbackPort(t *testing.T) {
	if err := serve([]string{"-docs-feedback", "-db", ""}); err == nil || err.Error() != "-docs-feedback requires -port 57704" {
		t.Fatalf("unexpected error %v", err)
	}
}
