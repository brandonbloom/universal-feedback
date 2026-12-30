// Command ufb writes, reads and sends feedback reports, and runs small receivers.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"syscall"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/brandonbloom/universal-feedback/sink"
	"github.com/urfave/cli/v3"
)

func main() {
	err := run(os.Args[1:])
	if err == nil {
		return
	}
	// The Mac app already said what went wrong.
	if exit := new(exec.ExitError); errors.As(err, &exit) {
		os.Exit(max(exit.ExitCode(), 1))
	}
	fmt.Fprintln(os.Stderr, err)
	os.Exit(1)
}

func run(args []string) error {
	return root().Run(context.Background(), append([]string{"ufb"}, args...))
}

// Help lists commands under these headings.
const (
	writing   = "Reports on this computer"
	sending   = "Sending"
	receiving = "Receiving"
	project   = "This project's site and tracker"
)

func root() *cli.Command {
	return &cli.Command{
		Name:        "ufb",
		Usage:       "write, read, send and receive feedback reports",
		Description: "UFB_URL names the site that send and reports use (default " + defaultSite + ").",
		Commands: []*cli.Command{
			packCommand(), collectCommand(),
			readingCommand("inspect", "print the details, message and files as JSON", inspect),
			readingCommand("verify", "check the whole report", func(*ufb.Report) error { return nil }), // Opening it verifies it.
			readingCommand("list", "print the paths of the files", list),
			readingCommand("screen", "name the kinds of private data in each file", func(r *ufb.Report) error {
				review, err := screen(r)
				if err != nil {
					return err
				}
				return output(review)
			}),
			catCommand(), scrubCommand(),
			sendCommand(), appCommand(),
			{Name: "reports", Category: sending, Usage: "list the reports you sent", Action: takes(0, 0, func(ctx context.Context, _ *cli.Command) error {
				return listReports(ctx)
			})},
			{Name: "read", Category: sending, Usage: "print a sent report and its conversation", ArgsUsage: "ADDRESS", Action: takes(1, 1, func(ctx context.Context, cmd *cli.Command) error {
				report, err := ufb.Client{}.Read(ctx, cmd.Args().First())
				if err != nil {
					return err
				}
				return output(report)
			})},
			{Name: "reply", Category: sending, Usage: "answer with a report, or with text from stdin", ArgsUsage: "ADDRESS REPORT|-", Action: takes(2, 2, func(ctx context.Context, cmd *cli.Command) error {
				return reply(ctx, cmd.Args().Get(0), cmd.Args().Get(1))
			})},
			{Name: "remove", Category: sending, Usage: "remove a sent report", ArgsUsage: "ADDRESS", Action: takes(1, 1, func(ctx context.Context, cmd *cli.Command) error {
				return ufb.Client{}.Remove(ctx, cmd.Args().First())
			})},
			sinkCommand(), mcpCommand(), serveCommand(), trackerCommand(),
		},
		Action: group,
		OnUsageError: func(_ context.Context, cmd *cli.Command, err error, _ bool) error {
			if name, ok := strings.CutPrefix(err.Error(), "flag provided but not defined: -"); ok {
				err = fmt.Errorf("unknown flag --%s", name)
			}
			return misused(cmd, err)
		},
		// main reports errors.
		ExitErrHandler: func(context.Context, *cli.Command, error) {},
	}
}

func misused(cmd *cli.Command, err error) error {
	return fmt.Errorf("%w (see %s --help)", err, cmd.FullName())
}

// group is the action of a command that only holds others.
func group(_ context.Context, cmd *cli.Command) error {
	if name := cmd.Args().First(); name != "" {
		return misused(cmd, fmt.Errorf("unknown command %q", name))
	}
	return cli.ShowSubcommandHelp(cmd)
}

// takes checks the number of arguments first. A negative most means any number.
func takes(least, most int, action cli.ActionFunc) cli.ActionFunc {
	return func(ctx context.Context, cmd *cli.Command) error {
		if n := cmd.NArg(); n < least || most >= 0 && n > most {
			if most == 0 {
				return misused(cmd, errors.New("this command takes only flags"))
			}
			return misused(cmd, fmt.Errorf("expected %s", cmd.ArgsUsage))
		}
		return action(ctx, cmd)
	}
}

// readingCommand makes a command that looks at one report.
func readingCommand(name, usage string, look func(*ufb.Report) error) *cli.Command {
	return &cli.Command{Name: name, Category: writing, Usage: usage, ArgsUsage: "REPORT",
		Description: "REPORT is a .ufb file, a directory or feedback.md.",
		Action: takes(1, 1, func(_ context.Context, cmd *cli.Command) error {
			r, err := ufb.Open(cmd.Args().First(), ufb.MaxUnpacked)
			if err != nil {
				return err
			}
			defer r.Close()
			return look(r)
		})}
}

func catCommand() *cli.Command {
	return &cli.Command{Name: "cat", Category: writing, Usage: "print one file of a report", ArgsUsage: "REPORT PATH",
		Action: takes(2, 2, func(_ context.Context, cmd *cli.Command) error {
			r, err := ufb.Open(cmd.Args().Get(0), ufb.MaxUnpacked)
			if err != nil {
				return err
			}
			defer r.Close()
			path := cmd.Args().Get(1)
			if path == ufb.MarkdownName {
				_, err := os.Stdout.Write(r.Markdown)
				return err
			}
			f, err := r.Open(path)
			if err != nil {
				return err
			}
			defer f.Close()
			_, err = io.Copy(os.Stdout, f)
			return err
		})}
}

func list(r *ufb.Report) error {
	fmt.Println(ufb.MarkdownName)
	for _, path := range r.Paths() {
		fmt.Println(path)
	}
	return nil
}

func output(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	enc.SetEscapeHTML(false)
	return enc.Encode(v)
}

func inspect(r *ufb.Report) error {
	type file struct {
		Path string `json:"path"`
		Size int64  `json:"size"`
	}
	view := struct {
		Fields  map[string]any `json:"fields"`
		Message string         `json:"message"`
		Files   []file         `json:"files"`
		Later   []string       `json:"later,omitempty"`
	}{r.Fields, r.Message, []file{}, nil}
	for _, path := range r.Paths() {
		f, err := r.Open(path)
		if err != nil {
			return err
		}
		size, err := io.Copy(io.Discard, f)
		if err = errors.Join(err, f.Close()); err != nil {
			return err
		}
		view.Files = append(view.Files, file{path, size})
	}
	for _, f := range r.Later {
		view.Later = append(view.Later, f.Path)
	}
	return output(view)
}

// draftFlags are the parts of a report that a command line can give.
type draftFlags struct {
	message, subject, app, version string
	fields                         []string
	selection                      diagnostics
	reviewed                       bool
	stacks, memory                 string
}

// flags belong to a command that sets DisableSliceFlagSeparator, because a detail may hold a comma.
func (f *draftFlags) flags() []cli.Flag {
	return slices.Concat([]cli.Flag{
		&cli.StringFlag{Name: "message", Usage: "report `TEXT` in Markdown, or - for stdin", Destination: &f.message},
		&cli.StringFlag{Name: "subject", Usage: "one line that sums up the report", Destination: &f.subject},
		&cli.StringFlag{Name: "app", Usage: "app the report is about", Destination: &f.app},
		&cli.StringFlag{Name: "version", Usage: "version of that app", Destination: &f.version},
		&cli.StringSliceFlag{Name: "field", Usage: "another detail as `NAME=VALUE` (repeatable)", Destination: &f.fields},
	}, f.selection.flags(), []cli.Flag{
		reviewedDumps(&f.reviewed),
		&cli.StringFlag{Name: goroutines, Usage: "attach a reviewed `FILE` of goroutine stacks (requires --reviewed-dumps)", Destination: &f.stacks},
		&cli.StringFlag{Name: core, Usage: "attach a reviewed core dump `FILE` (requires --reviewed-dumps)", Destination: &f.memory},
	})
}

// write finishes the draft with the chosen details and files.
func (f *draftFlags) write(files []string) (*ufb.Draft, error) {
	if f.stacks+f.memory != "" && !f.reviewed {
		return nil, errors.New("review selected Go dumps before packing, then pass --reviewed-dumps")
	}
	d := ufb.NewDraft("")
	for name, value := range map[string]string{"subject": f.subject, "app": f.app, "version": f.version} {
		if value != "" {
			d.Fields[name] = value
		}
	}
	for _, field := range f.fields {
		name, value, ok := strings.Cut(field, "=")
		if !ok || name == "" || name == "id" || name == "ufb" || name == "files" {
			return nil, errors.New("use --field NAME=VALUE with a name other than id, ufb or files")
		}
		d.Fields[name] = value
	}

	remaining := int64(ufb.MaxUnpacked)
	d.Message = f.message
	if f.message == "-" {
		data, err := io.ReadAll(io.LimitReader(os.Stdin, remaining+1))
		if err != nil {
			return nil, err
		}
		d.Message = string(data)
	}
	if fields := f.selection.snapshot(); len(fields) > 0 {
		data, err := json.MarshalIndent(fields, "", "  ")
		if err != nil {
			return nil, err
		}
		if err := d.AddData("system.json", append(data, '\n')); err != nil {
			return nil, err
		}
	}
	for _, dump := range []struct{ profile, path string }{{goroutines, f.stacks}, {core, f.memory}} {
		if dump.path == "" {
			continue
		}
		data, err := readFile(dump.path, remaining)
		if err != nil {
			return nil, err
		}
		if err := addDump(d, dump.profile, data); err != nil {
			return nil, err
		}
		remaining -= int64(len(data))
	}
	for _, path := range files {
		data, err := readFile(path, remaining)
		if err != nil {
			return nil, err
		}
		d.Attach(filepath.Base(path), data)
		remaining -= int64(len(data))
	}
	return d, nil
}

func packCommand() *cli.Command {
	var parts draftFlags
	var from string
	return &cli.Command{Name: "pack", Category: writing, Usage: "write a report to a file", ArgsUsage: "OUTPUT.ufb [FILE ...]",
		Description:               "Only the files and details you choose are included. Nothing is sent.",
		DisableSliceFlagSeparator: true,
		Flags: append(parts.flags(),
			&cli.StringFlag{Name: "from", Usage: "pack a finished feedback.md, or a `DIRECTORY` holding one with its files", Destination: &from}),
		Action: takes(1, -1, func(_ context.Context, cmd *cli.Command) error {
			path, files := cmd.Args().First(), cmd.Args().Tail()
			if from != "" {
				if cmd.NumFlags() != 1 || len(files) != 0 {
					return errors.New("--from packs a report as it is, so it takes no other flags or files")
				}
				r, err := ufb.Open(from, ufb.MaxUnpacked)
				if err != nil {
					return err
				}
				return errors.Join(save(path, r), r.Close())
			}
			d, err := parts.write(files)
			if err != nil {
				return err
			}
			return save(path, d)
		})}
}

// save writes a new file. It never replaces one.
func save(path string, report interface {
	WriteTo(io.Writer) (int64, error)
}) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	_, err = report.WriteTo(f)
	if err = errors.Join(err, f.Close()); err != nil {
		os.Remove(path)
	}
	return err
}

func scrubCommand() *cli.Command {
	var pattern string
	return &cli.Command{Name: "scrub", Category: writing, Usage: "copy a report without text that matches a pattern", ArgsUsage: "INPUT OUTPUT.ufb",
		Flags: []cli.Flag{&cli.StringFlag{Name: "pattern", Usage: "regular `EXPRESSION` for the text to replace", Required: true, Destination: &pattern}},
		Action: takes(2, 2, func(_ context.Context, cmd *cli.Command) error {
			return scrub(pattern, cmd.Args().Get(0), cmd.Args().Get(1))
		})}
}

// scrub copies a report without text that matches a pattern. It drops every detail
// but the subject, and refuses files it can't read as text.
func scrub(pattern, input, output string) error {
	re, err := regexp.Compile(pattern)
	if err != nil {
		return err
	}
	if re.MatchString("") {
		return errors.New("pattern matches empty text")
	}
	r, err := ufb.Open(input, ufb.MaxUnpacked)
	if err != nil {
		return err
	}
	defer r.Close()
	clean := func(text string) string { return re.ReplaceAllString(text, "[removed]") }
	d := ufb.NewDraft(clean(r.Message))
	d.Fields["subject"] = clean(r.Field("subject"))
	for _, path := range r.Paths() {
		data, ok, err := r.Text(path)
		if err != nil {
			return err
		}
		if !ok || isCore(path) {
			return fmt.Errorf("cannot scrub %q because it isn't text", path)
		}
		folder, name, _ := strings.Cut(path, "/")
		data = re.ReplaceAll(data, []byte("[removed]"))
		// A pattern that matches a name also matches the links to it, unless the
		// link is encoded. Then the file is still attached, only not in its place.
		if folder == "data" {
			err = d.AddData(clean(name), data)
		} else {
			d.Attach(clean(name), data)
		}
		if err != nil {
			return err
		}
	}
	return save(output, d)
}

func serveCommand() *cli.Command {
	var o serveOptions
	return &cli.Command{Name: "serve", Category: project, Usage: "run a receiver with the site and Studio in front of it",
		Flags: []cli.Flag{
			&cli.IntFlag{Name: "port", Value: 8787, Usage: "loopback port", Destination: &o.port},
			&cli.StringFlag{Name: "dir", Value: "feedback", Usage: "private folder for reports", Destination: &o.dir},
			&cli.StringFlag{Name: "site", Value: "dist", Usage: "static site directory", Destination: &o.site},
			&cli.StringFlag{Name: "local-sender-dir", Usage: "private approved `DIRECTORY` for single-user dev docs and Studio", Destination: &o.localSender},
			&cli.BoolFlag{Name: "docs-feedback", Usage: "let the docs site send to port 57704", Destination: &o.docs},
		},
		Action: takes(0, 0, func(ctx context.Context, _ *cli.Command) error { return serve(ctx, o) })}
}

type serveOptions struct {
	port                   int
	dir, site, localSender string
	docs                   bool
}

func serve(ctx context.Context, o serveOptions) error {
	if o.localSender != "" && !o.docs {
		return errors.New("--local-sender-dir requires --docs-feedback")
	}
	if o.docs && o.port != 57704 {
		return errors.New("--docs-feedback requires --port 57704")
	}
	store, err := sink.OpenStore(o.dir)
	if err != nil {
		return err
	}
	r := &receiver.Receiver{Feedback: &sink.Handler{Store: store, Name: "Local receiver", Visibility: "private", Tracker: true}}
	if o.site != "" {
		r.Site = http.FileServer(http.Dir(o.site))
	}
	if o.docs {
		r.Feedback.Origins = receiver.DocsOrigins
	}
	if o.localSender != "" {
		if err := r.EnableLocalSender(o.localSender); err != nil {
			return err
		}
	}
	srv := http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", o.port),
		Handler:           r,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       60 * time.Second,
	}
	stop, cancel := signal.NotifyContext(ctx, os.Interrupt, syscall.SIGTERM)
	defer cancel()
	return serveUntil(stop, &srv)
}

// serveUntil lets open requests finish, so replacing a running receiver
// doesn't cut off an upload.
func serveUntil(stop context.Context, srv *http.Server) error {
	failed := make(chan error, 1)
	go func() { failed <- srv.ListenAndServe() }()
	select {
	case err := <-failed:
		return err
	case <-stop.Done():
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	return srv.Shutdown(ctx)
}

type privacyReview struct {
	ufb.Screening
	Dumps []string `json:"goDumps,omitempty"`
}

func screen(r *ufb.Report) (privacyReview, error) {
	found, err := r.Screen()
	review := privacyReview{Screening: found}
	for _, path := range r.Paths() {
		if isDump(path) {
			review.Dumps = append(review.Dumps, path)
		}
		// Memory can look like text without being safe to judge as text.
		if isCore(path) && !slices.Contains(review.Unchecked, path) {
			review.Unchecked = append(review.Unchecked, path)
		}
	}
	return review, err
}
