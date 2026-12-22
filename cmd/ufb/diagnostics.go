package main

import (
	"bytes"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"runtime"
	"unicode/utf8"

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

// Dumps are data files, so their paths say what they are.
func isDump(path string) bool { return path == "data/"+goroutines+".txt" || isCore(path) }
func isCore(path string) bool { return path == "data/"+core+".bin" }

func reviewedDumps(flags *flag.FlagSet) *bool {
	return flags.Bool("reviewed-dumps", false, "confirm review of all selected Go dumps for this operation (may expose secrets and process memory)")
}

func addDump(d *ufb.Draft, profile string, data []byte) error {
	if profile == core {
		return d.AddData(core+".bin", data)
	}
	if !utf8.Valid(data) || bytes.IndexByte(data, 0) >= 0 {
		return errors.New("go-goroutines requires UTF-8 text without NUL bytes")
	}
	return d.AddData(goroutines+".txt", data)
}

func readFile(path string, remaining int64) ([]byte, error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("expected regular file %q", path)
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, remaining+1))
	if err != nil {
		return nil, err
	}
	if len(data) == 0 {
		return nil, fmt.Errorf("%q is empty", path)
	}
	if int64(len(data)) > remaining {
		return nil, fmt.Errorf("%q doesn't fit in the %d bytes left in the report", path, remaining)
	}
	return data, nil
}
