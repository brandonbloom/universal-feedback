package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"mime"
	"os"
	"path/filepath"
	"runtime"

	ufb "github.com/brandonbloom/universal-feedback"
)

type diagnostics struct {
	System  bool
	CPU     bool
	Runtime bool
}

func (d *diagnostics) register(f *flag.FlagSet) {
	f.BoolVar(&d.System, "system", false, "include OS and architecture")
	f.BoolVar(&d.CPU, "cpu", false, "include logical CPUs available to the CLI")
	f.BoolVar(&d.Runtime, "runtime", false, "include CLI Go version and GOMAXPROCS")
}

func (d diagnostics) snapshot() map[string]any {
	fields := map[string]any{}
	if d.System {
		fields["os"] = runtime.GOOS
		fields["arch"] = runtime.GOARCH
	}
	if d.CPU {
		fields["logicalCPUs"] = runtime.NumCPU()
	}
	if d.Runtime {
		fields["goVersion"] = runtime.Version()
		fields["gomaxprocs"] = runtime.GOMAXPROCS(0)
	}
	return fields
}

func collect(args []string) error {
	flags := flag.NewFlagSet("collect", flag.ContinueOnError)
	var selection diagnostics
	selection.register(flags)
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New("collect accepts only diagnostic flags")
	}
	if flags.NFlag() == 0 {
		selection.System = true
	}
	return output(selection.snapshot())
}

const (
	goroutines = "go-goroutines"
	core       = "go-core"
)

func isDump(a ufb.Artifact) bool {
	return a.Profile == goroutines || a.Profile == core
}

func reviewedDumps(flags *flag.FlagSet) *bool {
	return flags.Bool("reviewed-dumps", false, "confirm review of all selected Go dumps for this operation (may expose secrets and process memory)")
}

type attachment struct {
	Path    string
	Profile string
}

func (a attachment) read(remaining int64) ([]byte, error) {
	info, err := os.Stat(a.Path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("expected regular file %q", a.Path)
	}
	if info.Size() > remaining {
		return nil, fmt.Errorf("%q exceeds remaining bundle budget of %d bytes", a.Path, remaining)
	}
	f, err := os.Open(a.Path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, remaining+1))
	if err != nil {
		return nil, err
	}
	if len(data) == 0 || int64(len(data)) > remaining {
		return nil, fmt.Errorf("empty or oversized attachment %q", a.Path)
	}
	return data, nil
}

func (a attachment) attach(d *ufb.Draft, remaining int64) error {
	data, err := a.read(remaining)
	if err != nil {
		return err
	}
	name := filepath.Base(a.Path)
	kind := "application/octet-stream"
	switch a.Profile {
	case goroutines:
		name = "goroutines.txt"
		kind = "text/plain"
		if !ufb.CanScan(ufb.Artifact{MediaType: kind}, data) {
			return errors.New("go-goroutines requires UTF-8 text without NUL bytes")
		}
	case core:
		name = "core.bin"
	case "file":
		if media, _, err := mime.ParseMediaType(mime.TypeByExtension(filepath.Ext(name))); err == nil {
			kind = media
		}
	default:
		return errors.New("unknown attachment profile")
	}
	return d.Attach(name, kind, a.Profile, data)
}
