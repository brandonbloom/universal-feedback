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
	draft.Fields["subject"] = "Reorder tasks"
	draft.Fields["app"] = "Little List"
	draft.Fields["version"] = "0.1.0"

	// Record actions without copying task text.
	draft.Attach("activity.txt", []byte("Add task\nToggle task\n"))

	report, err := draft.Report()
	if err != nil {
		log.Fatal(err)
	}
	checks, err := report.Screen()
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(report.Field("subject"), "—", report.Message)
	fmt.Println("Files:", report.Paths())
	fmt.Println("Privacy flags:", checks.Flags)

	file, err := os.CreateTemp("", "reorder-tasks-*.ufb")
	if err != nil {
		log.Fatal(err)
	}
	if _, err := draft.WriteTo(file); err != nil {
		log.Fatal(err)
	}
	if err := file.Close(); err != nil {
		log.Fatal(err)
	}
	fmt.Println("Saved:", file.Name())
}
