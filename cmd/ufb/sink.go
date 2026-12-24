package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"time"

	"github.com/brandonbloom/universal-feedback/sink"
)

// serveSink runs a receiver on loopback.
func serveSink(args []string) error {
	flags := flag.NewFlagSet("sink", flag.ContinueOnError)
	port := flags.Int("port", 8788, "loopback port")
	dir := flags.String("dir", "feedback", "private folder for reports")
	name := flags.String("name", "", "who receives the feedback")
	visibility := flags.String("visibility", "", "public or private")
	formPath := flags.String("form", "", "JSON file listing details to ask for")
	tracker := flags.Bool("tracker", false, "let people on this computer follow, answer and remove reports")
	maxBytes := flags.Int64("max-bytes", 0, "largest request (default 32 MiB)")
	anyOrigin := flags.Bool("any-origin", false, "let web pages on every site send reports")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New(usage)
	}
	if *visibility != "" && *visibility != "public" && *visibility != "private" {
		return errors.New("-visibility must be public or private")
	}
	var form json.RawMessage
	if *formPath != "" {
		data, err := os.ReadFile(*formPath)
		if err != nil {
			return err
		}
		var groups []json.RawMessage
		if err := json.Unmarshal(data, &groups); err != nil {
			return fmt.Errorf("-form must be a JSON list: %w", err)
		}
		form = data
	}
	store, err := sink.OpenStore(*dir)
	if err != nil {
		return err
	}
	server := http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", *port),
		Handler:           &sink.Handler{Store: store, Name: *name, Visibility: *visibility, Form: form, Tracker: *tracker, MaxBytes: *maxBytes, AnyOrigin: *anyOrigin},
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       time.Minute,
	}
	return server.ListenAndServe()
}
