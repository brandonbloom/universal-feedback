# Command line

Build the Go CLI from the checkout with `go build -o bin/ufb ./cmd/ufb`. On Windows, use `bin/ufb.exe`. These examples use the executable from the repository root.

## Capture offline

```sh
bin/ufb collect
bin/ufb pack -message "Playback paused" -system sample.ufb examples/note.json
bin/ufb verify sample.ufb
bin/ufb inspect sample.ufb
bin/ufb list sample.ufb
bin/ufb screen sample.ufb
```

Collect previews the OS and architecture. Only `-system` includes that summary. Pass selected files after the output path. Use `-message -` to read standard input. Use `cat FILE.ufb PATH` to stream one member listed by `list`. Verification reads every payload without extraction. Screen reports pattern categories and the count of unchecked files.

## Scrub a copy

```sh
bin/ufb scrub -pattern '\bExampleUser\b' sample.ufb reviewed.ufb
```

This local experiment replaces matches in text, display names and the message. It assigns new IDs, drops app and trace context and converts attachments to plain text. Binary files and unsupported encodings stop the export. Inspect the result before sending. The source stays intact. Use synthetic examples because shell history and process listings may retain arguments.

## Deliver and retry

```sh
bin/ufb send reviewed.ufb
bin/ufb history
```

The default receiver is the [local demo](start.html). Set `UFB_URL` to choose a trusted origin. The CLI prints the receipt before uploading attachments. Check the exit status for completion. Rerun send with the same file to resume. Use `read ID` to inspect progress or `note ID MESSAGE` to append a follow-up.

The [Go SDK](go.html) also supports experimental YAML via `pack -yaml`. Use JSON archives for compatibility with Python. Both formats use JSON over HTTP.

## Inspect addenda together

```sh
bin/ufb pack -message "A second observation" follow-up.ufb
bin/ufb layers sample.ufb follow-up.ufb
```

The local view lists all files under `artifacts/<id>` and gives each manifest its own `layers/<order>-<bundle-id>/` directory. Pass `-cat PATH` before the input files to stream one member. The caller chooses the order and must have access to every layer. Repeated bundle or artifact IDs fail. No bytes are copied into a new archive or sent to a receiver.
