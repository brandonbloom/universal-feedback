package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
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
	reviewed := reviewedDumps(flags)
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 1 {
		return errors.New(usage)
	}
	r, err := ufb.Open(flags.Arg(0), ufb.MaxUnpacked)
	if err != nil {
		return err
	}
	defer r.Close()
	if !*reviewed && slices.ContainsFunc(r.Paths(), isDump) {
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
	if sent != nil {
		err = errors.Join(err, output(sent))
	}
	return err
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
