package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"

	ufb "github.com/brandonbloom/universal-feedback"
)

func siteAddress() string {
	if address := os.Getenv("UFB_URL"); address != "" {
		return address
	}
	return "http://127.0.0.1:8788"
}

func send(ctx context.Context, args []string) error {
	flags := flag.NewFlagSet("send", flag.ContinueOnError)
	flags.Usage = func() {
		fmt.Fprintln(flags.Output(), "ufb send REPORT\nufb send -message TEXT|- [flags] [FILE ...]\nPut flags before the files. With -message, this writes the report and sends it to UFB_URL.")
		flags.PrintDefaults()
	}
	parts := newDraftFlags(flags)
	if err := flags.Parse(args); err != nil {
		return err
	}
	writing, details := false, false
	flags.Visit(func(f *flag.Flag) {
		writing = writing || f.Name == "message"
		details = details || f.Name != "reviewed-dumps"
	})
	var r *ufb.Report
	var err error
	switch {
	case writing:
		d, writeErr := parts.write(flags.Args())
		if writeErr != nil {
			return writeErr
		}
		r, err = d.Report()
	case details || flags.NArg() != 1:
		return errors.New("name one finished report, or write one with -message (see ufb send -h)")
	default:
		r, err = ufb.Open(flags.Arg(0), ufb.MaxUnpacked)
	}
	if err != nil {
		return err
	}
	defer r.Close()
	if !*parts.reviewed && slices.ContainsFunc(r.Paths(), isDump) {
		return errors.New("review Go dumps and destination before sending, then pass -reviewed-dumps")
	}
	var client ufb.Client
	site, err := client.Discover(ctx, siteAddress())
	if err != nil {
		return err
	}
	if site.Send.URL == "" {
		return fmt.Errorf("this site only takes feedback by email, at %q", site.Email)
	}
	fmt.Fprintln(os.Stderr, "Sending to", describe(site))
	sent, err := client.Send(ctx, site, r)
	if err != nil && writing {
		err = errors.Join(err, keep(r))
	}
	if sent != nil {
		err = errors.Join(err, output(sent))
	}
	return err
}

// keep saves a report that may have arrived. Sending it again can't make a second
// one, but writing it again would.
func keep(r *ufb.Report) error {
	dir, err := os.MkdirTemp("", "ufb-")
	if err != nil {
		return err
	}
	path := filepath.Join(dir, "report.ufb")
	if err := save(path, r); err != nil {
		return err
	}
	return fmt.Errorf("the report is saved, so try again with: ufb send %q", path)
}

// describe says who gets a report, in words that a site can't disguise.
func describe(site *ufb.Site) string {
	text := site.Send.URL
	if site.Name != "" {
		text = fmt.Sprintf("%q at %s", site.Name, text)
	}
	switch site.Visibility {
	case "public":
		return text + ", where anyone can read it"
	case "private":
		return text + ", which says it keeps reports private"
	}
	return text + ", which doesn't say who can read it"
}

func listReports(ctx context.Context) error {
	var client ufb.Client
	site, err := client.Discover(ctx, siteAddress())
	if err != nil {
		return err
	}
	if site.Tracker.Reports == "" {
		return errors.New("this site doesn't let you follow reports")
	}
	all := []ufb.Tracked{}
	for next := site.Tracker.Reports; next != ""; {
		var page []ufb.Tracked
		if page, next, err = client.Reports(ctx, next); err != nil {
			return err
		}
		if len(page) == 0 {
			break
		}
		all = append(all, page...)
	}
	return output(all)
}

// reply sends a report as the answer, or plain text from stdin.
func reply(ctx context.Context, address, source string) error {
	var r *ufb.Report
	var err error
	if source == "-" {
		data, readErr := io.ReadAll(io.LimitReader(os.Stdin, 1<<20))
		if readErr != nil {
			return readErr
		}
		r, err = ufb.NewDraft(string(data)).Report()
	} else {
		r, err = ufb.Open(source, ufb.MaxUnpacked)
	}
	if err != nil {
		return err
	}
	defer r.Close()
	return ufb.Client{}.Reply(ctx, address, r)
}
