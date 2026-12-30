package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"

	"github.com/urfave/cli/v3"
)

// appCommand runs a command of the UFB Mac app. Apple lets only an app prove itself
// to a tracker, so the app does the sending.
func appCommand() *cli.Command {
	return &cli.Command{Name: "app", Category: sending, Usage: "send, reply, list or read as the UFB Mac app, which its own tracker knows",
		ArgsUsage: "send|reply|reports|read ...", SkipFlagParsing: true, Action: runApp}
}

func runApp(ctx context.Context, cmd *cli.Command) error {
	args := cmd.Args().Slice()
	if len(args) == 0 || args[0] == "-h" || args[0] == "--help" {
		args = []string{"help"}
	}
	switch args[0] {
	case "send", "reply", "reports", "read", "help":
	default:
		// The app would open its window.
		return misused(cmd, fmt.Errorf("unknown command %q", args[0]))
	}
	path, err := appPath()
	if err != nil {
		return err
	}
	app := exec.CommandContext(ctx, path, args...)
	app.Stdin, app.Stdout, app.Stderr = os.Stdin, os.Stdout, os.Stderr
	return app.Run()
}

// appPath finds the app's executable. UFB_APP names another copy of the app.
func appPath() (string, error) {
	app := os.Getenv("UFB_APP")
	if app == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		app = filepath.Join(home, "Library/Application Support/UFB/Dogfood/Current.app")
	}
	path := filepath.Join(app, "Contents/MacOS/Feedback")
	if _, err := os.Stat(path); err != nil {
		return "", errors.New("the UFB Mac app isn't installed here. Set UFB_APP to a copy of it")
	}
	return path, nil
}
