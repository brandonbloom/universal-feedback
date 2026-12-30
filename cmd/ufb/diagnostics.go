package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"runtime"
	"unicode/utf8"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/urfave/cli/v3"
)

type diagnostics struct {
	System  bool
	CPU     bool
	Runtime bool
}

func (d *diagnostics) flags() []cli.Flag {
	return []cli.Flag{
		&cli.BoolFlag{Name: "system", Usage: "include OS and architecture", Destination: &d.System},
		&cli.BoolFlag{Name: "cpu", Usage: "include logical CPUs available to the CLI", Destination: &d.CPU},
		&cli.BoolFlag{Name: "runtime", Usage: "include CLI Go version and GOMAXPROCS", Destination: &d.Runtime},
	}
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

func collectCommand() *cli.Command {
	var selection diagnostics
	return &cli.Command{Name: "collect", Category: writing, Usage: "preview diagnostics (default --system)", Flags: selection.flags(),
		Action: takes(0, 0, func(_ context.Context, cmd *cli.Command) error {
			if cmd.NumFlags() == 0 {
				selection.System = true
			}
			return output(selection.snapshot())
		})}
}

const (
	goroutines = "go-goroutines"
	core       = "go-core"
)

// Dumps are data files, so their paths say what they are.
func isDump(path string) bool { return path == "data/"+goroutines+".txt" || isCore(path) }
func isCore(path string) bool { return path == "data/"+core+".bin" }

func reviewedDumps(reviewed *bool) cli.Flag {
	return &cli.BoolFlag{Name: "reviewed-dumps", Usage: "confirm review of all selected Go dumps for this operation (may expose secrets and process memory)", Destination: reviewed}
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
