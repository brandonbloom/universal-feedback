// Command ufb inspects local feedback bundles and talks to a UFB receiver.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/google/uuid"
)

const usage = `ufb pack [-message TEXT|-] [-subject TEXT] [-app NAME] [-reporting-app NAME -reporting-app-version VERSION] [-system] [-cpu] [-runtime]
         [-reviewed-dumps] [-go-goroutines FILE] [-go-core FILE] OUTPUT.ufb [FILE ...]
ufb pack --markdown feedback.md [--resource LINK=FILE ...] OUTPUT.ufb
ufb collect [-system] [-cpu] [-runtime]  (preview only, defaults to -system)
ufb inspect|verify|list FILE.ufb|DIRECTORY|feedback.md
ufb screen FILE.ufb|DIRECTORY
ufb cat FILE.ufb PATH
ufb layers [-cat PATH] BASE.ufb ADDENDUM.ufb ...
ufb scrub -pattern REGEXP INPUT.ufb OUTPUT.ufb
ufb send [-reviewed-dumps] FILE.ufb
ufb history
ufb read ID
ufb note ID MESSAGE
ufb tracker [-credentials FILE] list [AFTER_REVISION]
ufb tracker [-credentials FILE] read ID REVISION
ufb tracker [-credentials FILE] preview ID REVISION ARTIFACT [PNG_OUTPUT]
ufb tracker [-credentials FILE] download ID REVISION ARTIFACT OUTPUT
ufb tracker [-credentials FILE] ask ID REVISION < QUESTION_FILE
ufb tracker [-credentials FILE] status ID REVISION STATUS
ufb mcp -receiver ORIGIN [-queue PRIVATE_DIRECTORY]
ufb serve [-port 8787] [-db inbox.db] [-site dist] [-docs-feedback] [-local-sender-dir DIR]
ufb sink [-port 8788] [-dir feedback] [-name NAME] [-audience public|private] [-form FILE] [-any-origin]  (draft spec)
Review offline with inspect and screen before sending. Core memory is unchecked.
Go dumps require -reviewed-dumps for both pack and send. Use pack -h for details.
Set UFB_URL for delivery (default http://127.0.0.1:8787).`

func main() {
	if err := run(os.Args[1:]); err != nil && !errors.Is(err, flag.ErrHelp) {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func output(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(v)
}

func run(args []string) error {
	if len(args) == 0 || args[0] == "-h" || args[0] == "--help" {
		fmt.Println(usage)
		return nil
	}
	op, args := args[0], args[1:]
	ctx := context.Background()
	c := ufb.Client{Origin: os.Getenv("UFB_URL")}
	if c.Origin == "" {
		c.Origin = "http://127.0.0.1:8787"
	}
	var reviewed bool
	switch op {
	case "pack":
		return pack(args)
	case "layers":
		return layers(args)
	case "collect":
		return collect(args)
	case "send":
		flags := flag.NewFlagSet("send", flag.ContinueOnError)
		consent := reviewedDumps(flags)
		if err := flags.Parse(args); err != nil {
			return err
		}
		if flags.NArg() != 1 {
			return errors.New(usage)
		}
		reviewed = *consent
		args = flags.Args()
	case "tracker":
		return runTracker(ctx, args)
	case "mcp":
		return serveMCP(ctx, args)
	case "serve":
		return serve(args)
	case "sink":
		return serveSink(args)
	case "scrub":
		return scrub(args)
	case "history":
		items, err := c.History(ctx)
		if err != nil {
			return err
		}
		return output(items)
	case "read", "note":
		if len(args) != 1 && op == "read" || len(args) != 2 && op == "note" {
			return errors.New(usage)
		}
		id, err := uuid.Parse(args[0])
		if err != nil {
			return err
		}
		if op == "note" {
			return c.Append(ctx, id, ufb.Note{ID: uuid.New(), Message: args[1]})
		}
		s, err := c.Read(ctx, id)
		if err != nil {
			return err
		}
		return output(s)
	default:
		if op == "cat" && len(args) != 2 || op != "cat" && len(args) != 1 {
			return errors.New(usage)
		}
	}
	if (op == "inspect" || op == "verify" || op == "list") && strings.EqualFold(filepath.Ext(args[0]), ".md") {
		if info, err := os.Stat(args[0]); err == nil && info.Mode().IsRegular() {
			m, err := readMarkdown(args[0])
			if err != nil {
				return err
			}
			switch op {
			case "inspect":
				return output(m)
			case "list":
				fmt.Println(filepath.Base(args[0]))
			}
			return nil
		}
	}
	b, err := ufb.OpenBundle(args[0])
	if err != nil {
		return err
	}
	defer b.Close()
	m := b.Manifest()
	switch op {
	case "verify":
		return nil
	case "inspect":
		return output(m)
	case "list":
		fmt.Println("feedback.yaml")
		for _, a := range m.Artifacts {
			fmt.Println(a.Path())
		}
		return nil
	case "cat":
		f, err := b.Open(args[1])
		if err != nil {
			return err
		}
		defer f.Close()
		_, err = io.Copy(os.Stdout, f)
		return err
	case "screen":
		review, err := screen(b)
		if err != nil {
			return err
		}
		return output(review)
	case "send":
		if !reviewed && slices.ContainsFunc(m.Artifacts, isDump) {
			return errors.New("review Go dumps and destination before sending, then pass -reviewed-dumps")
		}
		r, err := c.Submit(ctx, m)
		if err != nil {
			return err
		}
		if err = output(r); err != nil {
			return err
		}
		return c.Resume(ctx, b)
	default:
		return errors.New(usage)
	}
}

func pack(args []string) error {
	flags := flag.NewFlagSet("pack", flag.ContinueOnError)
	flags.Usage = func() {
		fmt.Fprintln(flags.Output(), "ufb pack [flags] OUTPUT.ufb [FILE ...]\nPut flags before the output. Use -go-goroutines for UTF-8 stacks and -go-core for opaque memory dumps.\nOnly selected fields and files are included. No upload.")
		flags.PrintDefaults()
	}
	var markdown string
	flags.Func("markdown", "pack a standalone Markdown report with YAML front matter", func(path string) error {
		if path == "" || markdown != "" {
			return errors.New("provide one Markdown file")
		}
		markdown = path
		return nil
	})
	var resources markdownResources
	flags.Func("resource", "map a relative or HTTPS Markdown destination to a selected file (LINK=FILE, repeatable)", resources.add)
	msg := flags.String("message", "", "report text or - for stdin")
	subject := flags.String("subject", "", "optional single-line report subject")
	app := flags.String("app", "", "application under discussion")
	reportingApp := flags.String("reporting-app", "", "application creating the report")
	reportingVersion := flags.String("reporting-app-version", "", "version of the reporting application")
	var selection diagnostics
	selection.register(flags)
	reviewed := reviewedDumps(flags)
	var files []attachment
	for _, profile := range []string{goroutines, core} {
		flags.Func(profile, "attach a reviewed local `file` (repeatable, requires -reviewed-dumps)", func(path string) error {
			files = append(files, attachment{Path: path, Profile: profile})
			return nil
		})
	}

	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() < 1 {
		return errors.New(usage)
	}
	if markdown != "" || len(resources) > 0 {
		other := false
		flags.Visit(func(f *flag.Flag) {
			if f.Name != "markdown" && f.Name != "resource" {
				other = true
			}
		})
		if other || flags.NArg() != 1 || markdown == "" {
			return errors.New("use ufb pack --markdown feedback.md [--resource LINK=FILE ...] OUTPUT.ufb")
		}
		return packMarkdown(markdown, flags.Arg(0), resources)
	}
	if len(files) > 0 && !*reviewed {
		return errors.New("review selected Go dumps before packing, then pass -reviewed-dumps")
	}
	for _, path := range flags.Args()[1:] {
		files = append(files, attachment{Path: path, Profile: "file"})
	}
	if *msg == "-" {
		raw, err := io.ReadAll(io.LimitReader(os.Stdin, ufb.MaxManifest+1))
		if err != nil {
			return err
		}
		*msg = string(raw)
	}
	d := ufb.NewDraft(*msg)
	d.Manifest.App = *app
	d.Manifest.ReportingApp, d.Manifest.ReportingAppVersion = *reportingApp, *reportingVersion
	d.Manifest.Subject = *subject
	remaining := int64(ufb.MaxBytes)
	if fields := selection.snapshot(); len(fields) > 0 {
		data, err := json.Marshal(fields)
		if err != nil {
			return err
		}
		if err := d.Attach("system.json", "application/json", "system", data); err != nil {
			return err
		}
		remaining -= int64(len(data))
	}
	if len(files)+len(d.Manifest.Artifacts) > ufb.MaxFiles {
		return fmt.Errorf("maximum %d attachments including diagnostics", ufb.MaxFiles)
	}
	for _, file := range files {
		if err := file.attach(d, remaining); err != nil {
			return err
		}
		remaining -= d.Manifest.Artifacts[len(d.Manifest.Artifacts)-1].Size
	}
	return save(flags.Arg(0), d)
}

func save(path string, d *ufb.Draft) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	if err = errors.Join(d.WriteToZIP(f), f.Close()); err != nil {
		os.Remove(path)
	}
	return err
}

// Scrubbing deliberately drops context and refuses unsupported files.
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
	b, err := ufb.OpenBundle(flags.Arg(0))
	if err != nil {
		return err
	}
	defer b.Close()
	m := b.Manifest()
	d := ufb.NewDraft(re.ReplaceAllString(m.Message, "[removed]"))
	d.Manifest.Subject = re.ReplaceAllString(m.Subject, "[removed]")
	if d.Manifest.Subject == m.Subject {
		d.Manifest.SubjectSource = m.SubjectSource
	}
	for _, a := range m.Artifacts {
		data, err := fs.ReadFile(b, a.Path())
		if err != nil {
			return err
		}
		if a.Profile == core || !ufb.CanScan(a, data) {
			return errors.New("cannot scrub binary or unsupported attachment")
		}
		// Treat redacted structured text as plain text to avoid claiming schema validity.
		if err := d.Attach(re.ReplaceAllString(a.Name, "[removed]"), "text/plain", "file", re.ReplaceAll(data, []byte("[removed]"))); err != nil {
			return err
		}
	}
	return save(flags.Arg(1), d)
}

func serve(args []string) error {
	flags := flag.NewFlagSet("serve", flag.ContinueOnError)
	port := flags.Int("port", 8787, "loopback port")
	db := flags.String("db", "inbox.db", "Go inbox database")
	site := flags.String("site", "dist", "static site directory")
	localSender := flags.String("local-sender-dir", "", "private approved directory for single-user dev docs and Studio")
	docs := flags.Bool("docs-feedback", false, "allow docs dogfood form delivery on port 57704")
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
	var handler http.Handler
	if *site != "" {
		handler = http.FileServer(http.Dir(*site))
	}
	r, err := receiver.Open(*db, handler)
	if err != nil {
		return err
	}
	defer r.Close()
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
	if *docs {
		srv.Handler = http.HandlerFunc(r.ServeDocsFeedback)
	}
	return srv.ListenAndServe()
}

func layers(args []string) error {
	flags := flag.NewFlagSet("layers", flag.ContinueOnError)
	path := flags.String("cat", "", "stream a single virtual path")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() < 2 {
		return errors.New(usage)
	}
	var bundles []*ufb.Bundle
	for _, file := range flags.Args() {
		b, err := ufb.OpenBundle(file)
		if err != nil {
			return err
		}
		defer b.Close()
		bundles = append(bundles, b)
	}
	view, err := ufb.Layers(bundles...)
	if err != nil {
		return err
	}
	if *path != "" {
		f, err := view.Open(*path)
		if err != nil {
			return err
		}
		defer f.Close()
		_, err = io.Copy(os.Stdout, f)
		return err
	}
	return fs.WalkDir(view, ".", func(name string, entry fs.DirEntry, err error) error {
		if err == nil && !entry.IsDir() {
			_, err = fmt.Println(name)
		}
		return err
	})
}

type privacyReview struct {
	ufb.Screening
	UncheckedPaths []string `json:"uncheckedPaths,omitempty"`
	Dumps          []string `json:"goDumpPaths,omitempty"`
}

func screen(b *ufb.Bundle) (privacyReview, error) {
	var review privacyReview
	m := b.Manifest()
	data, err := json.Marshal(m)
	if err != nil {
		return review, err
	}
	review.ScanText(data)
	for _, a := range m.Artifacts {
		if isDump(a) {
			review.Dumps = append(review.Dumps, a.Path())
		}
		if a.Profile != core {
			data, err := fs.ReadFile(b, a.Path())
			if err != nil {
				return review, err
			}
			if ufb.CanScan(a, data) {
				review.ScanText(data)
				continue
			}
		}
		review.UncheckedPaths = append(review.UncheckedPaths, a.Path())
	}
	review.Unchecked = len(review.UncheckedPaths)
	return review, nil
}
