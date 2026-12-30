package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/urfave/cli/v3"
)

const defaultSite = "http://127.0.0.1:8788"

func siteAddress() string {
	if address := os.Getenv("UFB_URL"); address != "" {
		return address
	}
	return defaultSite
}

func sendCommand() *cli.Command {
	var parts draftFlags
	return &cli.Command{Name: "send", Category: sending, Usage: "send a report to UFB_URL",
		UsageText:                 "ufb send REPORT\nufb send --message TEXT|- [options] [FILE ...]",
		Description:               "With --message, this writes the report too.",
		ArgsUsage:                 "REPORT",
		DisableSliceFlagSeparator: true, Flags: parts.flags(),
		Action: func(ctx context.Context, cmd *cli.Command) error { return send(ctx, cmd, &parts) }}
}

func send(ctx context.Context, cmd *cli.Command, parts *draftFlags) error {
	writing := cmd.IsSet("message")
	details := slices.ContainsFunc(cmd.FlagNames(), func(name string) bool { return name != "reviewed-dumps" })
	var r *ufb.Report
	var err error
	switch {
	case writing:
		d, writeErr := parts.write(cmd.Args().Slice())
		if writeErr != nil {
			return writeErr
		}
		r, err = d.Report()
	case details || cmd.NArg() != 1:
		return misused(cmd, errors.New("name one finished report, or write one with --message"))
	default:
		r, err = ufb.Open(cmd.Args().First(), ufb.MaxUnpacked)
	}
	if err != nil {
		return err
	}
	defer r.Close()
	if !parts.reviewed && slices.ContainsFunc(r.Paths(), isDump) {
		return errors.New("review Go dumps and destination before sending, then pass --reviewed-dumps")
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
