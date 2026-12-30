// Command ufb writes, reads and sends feedback reports, and runs small receivers.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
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
)

const usage = `Write and read reports. Nothing is sent.
  ufb pack [flags] OUTPUT.ufb [FILE ...]   (see ufb pack -h)
  ufb pack -from feedback.md|DIRECTORY OUTPUT.ufb
  ufb collect [-system] [-cpu] [-runtime]  (preview, defaults to -system)
  ufb inspect|verify|list|screen REPORT    (a .ufb file, a directory or feedback.md)
  ufb cat REPORT PATH
  ufb scrub -pattern REGEXP INPUT OUTPUT.ufb

Send reports and follow them. UFB_URL names the site (default http://127.0.0.1:8788).
  ufb send [-reviewed-dumps] REPORT
  ufb send -message TEXT|- [flags] [FILE ...]   (writes the report too, see ufb send -h)
  ufb reports
  ufb read ADDRESS
  ufb reply ADDRESS REPORT|-
  ufb remove ADDRESS

Send as the UFB Mac app, which its own tracker knows. No window opens.
  ufb app send|reply|reports|read ...      (see ufb app help)

Receive reports on this computer.
  ufb sink [-tracker] [-port 8788] [-dir feedback] [-name NAME] [-visibility public|private] [-form FILE] [-max-bytes N] [-any-origin]
  ufb mcp -receiver SITE

For this project's own site, queue and tracker.
  ufb mcp -receiver ORIGIN -queue PRIVATE_DIRECTORY
  ufb serve [-port 8787] [-dir feedback] [-site dist] [-docs-feedback] [-local-sender-dir DIR]
  ufb tracker [-credentials FILE] list [AFTER_REVISION]
  ufb tracker [-credentials FILE] read ID REVISION
  ufb tracker [-credentials FILE] preview ID REVISION FILE_NUMBER [PNG_OUTPUT]
  ufb tracker [-credentials FILE] download ID REVISION FILE_NUMBER OUTPUT
  ufb tracker [-credentials FILE] ask ID REVISION < QUESTION_FILE
  ufb tracker [-credentials FILE] status ID REVISION STATUS`

func main() {
	if err := run(os.Args[1:]); err != nil && !errors.Is(err, flag.ErrHelp) {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func output(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	enc.SetEscapeHTML(false)
	return enc.Encode(v)
}

func run(args []string) error {
	if len(args) == 0 || args[0] == "-h" || args[0] == "--help" {
		fmt.Println(usage)
		return nil
	}
	op, args := args[0], args[1:]
	ctx := context.Background()
	switch op {
	case "pack":
		return pack(args)
	case "collect":
		return collect(args)
	case "scrub":
		return scrub(args)
	case "send":
		return send(ctx, args)
	case "app":
		return runApp(ctx, args)
	case "tracker":
		return runTracker(ctx, args)
	case "mcp":
		return serveMCP(ctx, args)
	case "serve":
		return serve(args)
	case "sink":
		return serveSink(args)
	}
	want, ok := map[string]int{
		"inspect": 1, "verify": 1, "list": 1, "screen": 1, "cat": 2,
		"reports": 0, "read": 1, "reply": 2, "remove": 1,
	}[op]
	if !ok || len(args) != want {
		return errors.New(usage)
	}
	var client ufb.Client
	switch op {
	case "reports":
		return listReports(ctx)
	case "read":
		report, err := client.Read(ctx, args[0])
		if err != nil {
			return err
		}
		return output(report)
	case "reply":
		return reply(ctx, args[0], args[1])
	case "remove":
		return client.Remove(ctx, args[0])
	}

	r, err := ufb.Open(args[0], ufb.MaxUnpacked)
	if err != nil {
		return err
	}
	defer r.Close()
	switch op {
	case "inspect":
		return inspect(r)
	case "list":
		fmt.Println(ufb.MarkdownName)
		for _, path := range r.Paths() {
			fmt.Println(path)
		}
	case "screen":
		review, err := screen(r)
		if err != nil {
			return err
		}
		return output(review)
	case "cat":
		if args[1] == ufb.MarkdownName {
			_, err := os.Stdout.Write(r.Markdown)
			return err
		}
		f, err := r.Open(args[1])
		if err != nil {
			return err
		}
		defer f.Close()
		_, err = io.Copy(os.Stdout, f)
		return err
	}
	return nil // Opening the report verified it.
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
	flags          *flag.FlagSet
	draft          *ufb.Draft
	message        *string
	selection      diagnostics
	reviewed       *bool
	stacks, memory *string
}

func newDraftFlags(flags *flag.FlagSet) *draftFlags {
	d := ufb.NewDraft("")
	f := &draftFlags{flags: flags, draft: d}
	f.message = flags.String("message", "", "report text in Markdown, or - for stdin")
	for name, help := range map[string]string{
		"subject": "one line that sums up the report",
		"app":     "app the report is about",
		"version": "version of that app",
	} {
		flags.Func(name, help, func(value string) error { d.Fields[name] = value; return nil })
	}
	flags.Func("field", "another detail as `name=value` (repeatable)", func(value string) error {
		name, value, ok := strings.Cut(value, "=")
		if !ok || name == "" || name == "id" || name == "ufb" || name == "files" {
			return errors.New("use NAME=VALUE with a name other than id, ufb or files")
		}
		d.Fields[name] = value
		return nil
	})
	f.selection.register(flags)
	f.reviewed = reviewedDumps(flags)
	f.stacks = flags.String(goroutines, "", "attach a reviewed `file` of goroutine stacks (requires -reviewed-dumps)")
	f.memory = flags.String(core, "", "attach a reviewed core dump `file` (requires -reviewed-dumps)")
	return f
}

// write finishes the draft with the chosen details and files.
func (f *draftFlags) write(files []string) (*ufb.Draft, error) {
	d := f.draft
	if *f.stacks+*f.memory != "" && !*f.reviewed {
		return nil, errors.New("review selected Go dumps before packing, then pass -reviewed-dumps")
	}

	remaining := int64(ufb.MaxUnpacked)
	d.Message = *f.message
	if *f.message == "-" {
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
	for _, dump := range []struct{ profile, path string }{{goroutines, *f.stacks}, {core, *f.memory}} {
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

func pack(args []string) error {
	flags := flag.NewFlagSet("pack", flag.ContinueOnError)
	flags.Usage = func() {
		fmt.Fprintln(flags.Output(), "ufb pack [flags] OUTPUT.ufb [FILE ...]\nPut flags before the output. Only the files and details you choose are included. Nothing is sent.")
		flags.PrintDefaults()
	}
	from := flags.String("from", "", "pack a finished feedback.md, or a `directory` holding one with its files")
	parts := newDraftFlags(flags)
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() < 1 {
		return errors.New(usage)
	}
	if *from != "" {
		if flags.NFlag() != 1 || flags.NArg() != 1 {
			return errors.New("-from packs a report as it is, so it takes no other flags or files")
		}
		r, err := ufb.Open(*from, ufb.MaxUnpacked)
		if err != nil {
			return err
		}
		return errors.Join(save(flags.Arg(0), r), r.Close())
	}
	d, err := parts.write(flags.Args()[1:])
	if err != nil {
		return err
	}
	return save(flags.Arg(0), d)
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

// scrub copies a report without text that matches a pattern. It drops every detail
// but the subject, and refuses files it can't read as text.
func scrub(args []string) error {
	flags := flag.NewFlagSet("scrub", flag.ContinueOnError)
	pattern := flags.String("pattern", "", "regular expression for text replacement")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if *pattern == "" || flags.NArg() != 2 {
		return errors.New(usage)
	}
	re, err := regexp.Compile(*pattern)
	if err != nil {
		return err
	}
	if re.MatchString("") {
		return errors.New("pattern matches empty text")
	}
	r, err := ufb.Open(flags.Arg(0), ufb.MaxUnpacked)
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
	return save(flags.Arg(1), d)
}

func serve(args []string) error {
	flags := flag.NewFlagSet("serve", flag.ContinueOnError)
	port := flags.Int("port", 8787, "loopback port")
	dir := flags.String("dir", "feedback", "private folder for reports")
	site := flags.String("site", "dist", "static site directory")
	localSender := flags.String("local-sender-dir", "", "private approved directory for single-user dev docs and Studio")
	docs := flags.Bool("docs-feedback", false, "let the docs site send to port 57704")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New(usage)
	}
	if *localSender != "" && !*docs {
		return errors.New("-local-sender-dir requires -docs-feedback")
	}
	if *docs && *port != 57704 {
		return errors.New("-docs-feedback requires -port 57704")
	}
	store, err := sink.OpenStore(*dir)
	if err != nil {
		return err
	}
	r := &receiver.Receiver{Feedback: &sink.Handler{Store: store, Name: "Local receiver", Visibility: "private", Tracker: true}}
	if *site != "" {
		r.Site = http.FileServer(http.Dir(*site))
	}
	if *docs {
		r.Feedback.Origins = receiver.DocsOrigins
	}
	if *localSender != "" {
		if err := r.EnableLocalSender(*localSender); err != nil {
			return err
		}
	}
	srv := http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", *port),
		Handler:           r,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       60 * time.Second,
	}
	stop, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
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
