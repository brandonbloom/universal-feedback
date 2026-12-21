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
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/brandonbloom/universal-feedback/receiver"
	"github.com/google/uuid"
)

const usage = `ufb pack [-message TEXT|-] [-app NAME] [-system] [-yaml] OUTPUT.ufb [FILE ...]
ufb collect
ufb inspect|verify|list|screen FILE.ufb
ufb cat FILE.ufb PATH
ufb layers [-cat PATH] BASE.ufb ADDENDUM.ufb ...
ufb scrub -pattern REGEXP INPUT.ufb OUTPUT.ufb
ufb send FILE.ufb
ufb history
ufb read ID
ufb note ID MESSAGE
ufb serve [-port 8787] [-db inbox.db] [-site dist]
Set UFB_URL for delivery (default http://127.0.0.1:8787).`

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func output(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(v)
}

func system() map[string]string { return map[string]string{"os": runtime.GOOS, "arch": runtime.GOARCH} }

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
	switch op {
	case "pack":
		return pack(args)
	case "layers":
		return layers(args)
	case "collect":
		return output(system())
	case "serve":
		return serve(args)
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
		var review ufb.Screening
		data, _ := json.Marshal(m)
		review.ScanText(data)
		for _, a := range m.Artifacts {
			data, err := fs.ReadFile(b, a.Path())
			if err != nil {
				return err
			}
			review.ScanFile(a, data)
		}
		return output(review)
	case "send":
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
	msg := flags.String("message", "", "report text or - for stdin")
	app := flags.String("app", "", "application label")
	collect := flags.Bool("system", false, "attach OS and architecture")
	yaml := flags.Bool("yaml", false, "experimental YAML archive")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() < 1 {
		return errors.New(usage)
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
	remaining := int64(ufb.MaxBytes)
	if *collect {
		data, _ := json.Marshal(system())
		if err := d.Attach("system.json", "application/json", "system", data); err != nil {
			return err
		}
		remaining -= int64(len(data))
	}
	for _, path := range flags.Args()[1:] {
		f, err := os.Open(path)
		if err != nil {
			return err
		}
		data, err := io.ReadAll(io.LimitReader(f, remaining+1))
		f.Close()
		if err != nil {
			return err
		}
		kind, _, _ := mime.ParseMediaType(mime.TypeByExtension(filepath.Ext(path)))
		if kind == "" {
			kind = "application/octet-stream"
		}
		if err = d.Attach(filepath.Base(path), kind, "file", data); err != nil {
			return err
		}
		remaining -= int64(len(data))
	}
	return save(flags.Arg(0), d, *yaml)
}

func save(path string, d *ufb.Draft, yaml bool) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	if err = errors.Join(d.WriteToZIP(f, yaml), f.Close()); err != nil {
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
	for _, a := range m.Artifacts {
		data, err := fs.ReadFile(b, a.Path())
		if err != nil {
			return err
		}
		if !ufb.CanScan(a, data) {
			return errors.New("cannot scrub binary or unsupported attachment")
		}
		// Treat redacted structured text as plain text to avoid claiming schema validity.
		if err := d.Attach(re.ReplaceAllString(a.Name, "[removed]"), "text/plain", "file", re.ReplaceAll(data, []byte("[removed]"))); err != nil {
			return err
		}
	}
	return save(flags.Arg(1), d, false)
}

func serve(args []string) error {
	flags := flag.NewFlagSet("serve", flag.ContinueOnError)
	port := flags.Int("port", 8787, "loopback port")
	db := flags.String("db", "inbox.db", "Go inbox database")
	site := flags.String("site", "dist", "static site directory")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New(usage)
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
	srv := http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", *port),
		Handler:           r,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       60 * time.Second,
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
