// This example demonstrates embedded feedback in Little List without a receiver.
package main

import (
	"fmt"
	"log"
	"os"

	ufb "github.com/brandonbloom/universal-feedback"
)

func main() {
	draft := ufb.NewDraft("Can I drag a task to the top of the list?")
	draft.Manifest.Subject = "Reorder tasks"
	draft.Manifest.App = "Little List"
	draft.Manifest.ReportingApp = "Little List"
	draft.Manifest.ReportingAppVersion = "0.1.0"

	// Record actions without copying task text.
	activity := []byte("Add task\nToggle task\n")
	if err := draft.Attach("activity.txt", "text/plain", "file", activity); err != nil {
		log.Fatal(err)
	}
	file, err := os.CreateTemp("", "reorder-tasks-*.ufb")
	if err != nil {
		log.Fatal(err)
	}
	writeErr := draft.WriteToZIP(file)
	closeErr := file.Close()
	if writeErr != nil {
		log.Fatal(writeErr)
	}
	if closeErr != nil {
		log.Fatal(closeErr)
	}
	bundle, err := ufb.OpenBundle(file.Name())
	if err != nil {
		log.Fatal(err)
	}
	defer bundle.Close()
	checks, err := bundle.Review()
	if err != nil {
		log.Fatal(err)
	}
	report := bundle.Manifest()
	fmt.Println(report.Subject, "—", report.Message)
	fmt.Println("Attachment:", report.Artifacts[0].Name)
	fmt.Println("Privacy checks:", checks)
	fmt.Println("Saved:", file.Name())
}
