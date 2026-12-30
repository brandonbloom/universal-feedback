package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"time"

	"github.com/brandonbloom/universal-feedback/sink"
	"github.com/urfave/cli/v3"
)

func sinkCommand() *cli.Command {
	var o sinkOptions
	return &cli.Command{Name: "sink", Category: receiving, Usage: "run a receiver on loopback",
		Flags: []cli.Flag{
			&cli.IntFlag{Name: "port", Value: 8788, Usage: "loopback port", Destination: &o.port},
			&cli.StringFlag{Name: "dir", Value: "feedback", Usage: "private folder for reports", Destination: &o.dir},
			&cli.StringFlag{Name: "name", Usage: "who receives the feedback", Destination: &o.name},
			&cli.StringFlag{Name: "visibility", Usage: "public or private", Destination: &o.visibility},
			&cli.StringFlag{Name: "form", Usage: "JSON `FILE` listing details to ask for", Destination: &o.form},
			&cli.BoolFlag{Name: "tracker", Usage: "let people on this computer follow, answer and remove reports", Destination: &o.tracker},
			&cli.Int64Flag{Name: "max-bytes", Usage: "largest request", DefaultText: "32 MiB", Destination: &o.maxBytes},
			&cli.BoolFlag{Name: "any-origin", Usage: "let web pages on every site send reports", Destination: &o.anyOrigin},
		},
		Action: takes(0, 0, func(context.Context, *cli.Command) error { return serveSink(o) })}
}

type sinkOptions struct {
	port                        int
	dir, name, visibility, form string
	tracker, anyOrigin          bool
	maxBytes                    int64
}

func serveSink(o sinkOptions) error {
	if o.visibility != "" && o.visibility != "public" && o.visibility != "private" {
		return errors.New("--visibility must be public or private")
	}
	var form json.RawMessage
	if o.form != "" {
		data, err := os.ReadFile(o.form)
		if err != nil {
			return err
		}
		var groups []json.RawMessage
		if err := json.Unmarshal(data, &groups); err != nil {
			return fmt.Errorf("--form must be a JSON list: %w", err)
		}
		form = data
	}
	store, err := sink.OpenStore(o.dir)
	if err != nil {
		return err
	}
	server := http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", o.port),
		Handler:           &sink.Handler{Store: store, Name: o.name, Visibility: o.visibility, Form: form, Tracker: o.tracker, MaxBytes: o.maxBytes, AnyOrigin: o.anyOrigin},
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       time.Minute,
	}
	return server.ListenAndServe()
}
