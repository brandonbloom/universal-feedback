package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
)

// runApp runs a command of the UFB Mac app. Apple lets only an app prove itself to a
// tracker, so the app does the sending.
func runApp(ctx context.Context, args []string) error {
	if len(args) == 0 {
		args = []string{"help"}
	}
	switch args[0] {
	case "send", "reply", "reports", "read", "help":
	default:
		// The app would open its window.
		return errors.New(usage)
	}
	path, err := appPath()
	if err != nil {
		return err
	}
	cmd := exec.CommandContext(ctx, path, args...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	return cmd.Run()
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
