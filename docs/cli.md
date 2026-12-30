# Command line

Build the Go CLI from the checkout with `go build -o bin/ufb ./cmd/ufb`. On Windows, use `bin/ufb.exe`. These examples use the executable from the repository root.

The CLI writes the bundle in the [sink spec](sink.html).

## Write a report offline

```sh
bin/ufb pack --message "Playback paused" --subject "Playback issue" --system sample.ufb README.md
bin/ufb inspect sample.ufb
bin/ufb list sample.ufb
bin/ufb screen sample.ufb
```

Files after the output path are attached under their own names. `ufb COMMAND --help` lists every flag. `--app` and `--version` name the product the report is about, and `--field NAME=VALUE` adds any other detail. Keep private text out of shell history: `--message -` reads standard input. The CLI never replaces a file.

<h2 id="markdown">Pack a finished report</h2>

A report can be [a single Markdown file](sink.html). Inspect or send it directly, with no packing.

To add files, make a folder that holds `feedback.md` and an `attachments` folder. Show a picture between two paragraphs with a line such as `![Task order](attachments/order.png)`. Then pack the folder, or zip it yourself.

```sh
bin/ufb verify report
bin/ufb pack --from report report.ufb
```

`--from` keeps the text exactly as it is. Give `feedback.md` an `id`, so that sending it twice is safe. The CLI refuses a folder that holds anything else, because it may be private.

## Preview optional diagnostics

`collect` prints JSON locally. With no flags it previews `--system`. With flags it shows only the requested fields.

| Flag | Fields in data/system.json |
| --- | --- |
| `--system` | OS and architecture of the CLI binary |
| `--cpu` | Logical CPUs available to the CLI at startup |
| `--runtime` | CLI Go version and GOMAXPROCS |

Repeat the flags on `pack` to include a fresh copy. These values describe the CLI's own environment, which can differ from the affected app's. The collectors omit host names, user names, environment listings and command lines.

## Attach reviewed Go dumps

Stacks can reveal source paths and arguments. Core dumps can hold credentials, private messages and other process memory. Leave them out if you can't review them.

```sh
printf 'goroutine 1 [running]:\nexample.main()\n' > stacks.txt
printf '\000\001\002' > sample.bin
bin/ufb pack --reviewed-dumps --go-goroutines stacks.txt --go-core sample.bin dumps.ufb
bin/ufb screen dumps.ufb
```

They become `data/go-goroutines.txt`, which must be UTF-8 text, and `data/go-core.bin`, which is never scanned or scrubbed. Both `pack` and `send` need `--reviewed-dumps`. A dump attached as an ordinary file skips this check, because the CLI can't tell what a file holds.

## Review and scrub

`verify` checks the whole report. `screen` names the kinds of private data it finds in each file and lists the files only a person can check. A clean result proves nothing. See [privacy limits](privacy.html). `cat REPORT PATH` prints one file from `list`. Treat it as untrusted.

```sh
bin/ufb scrub --pattern '\bExampleUser\b' sample.ufb reviewed.ufb
```

`scrub` replaces matches in the message, subject, file names and text files of a copy. It drops every other detail and gives the copy a new ID. It stops at a file it can't read as text. Inspect the result before sending.

## Send and follow

Start a [receiver](receiver.html) in another shell, then send to it.

```sh
bin/ufb sink --tracker --dir "$(mktemp -d)"
```

```sh
bin/ufb send reviewed.ufb
bin/ufb reports
```

To write a report and send it in one step, use `--message` with any of the flags and files that [`pack`](#write-a-report-offline) takes. If it fails after writing, the CLI saves the report and says how to send the same one again.

```sh
bin/ufb send --message "Playback paused" --subject "Playback issue" README.md
```

Set `UFB_URL` to any page of the site that should get the report. The CLI reads the site's description, prints where the report goes and who can read it, then sends it. Check the exit status. To retry, run the same command again.

If the receiver is a [tracker](tracker.html), the answer includes a `report` address. Use it to follow up.

```sh
bin/ufb read ADDRESS
echo "It works now." | bin/ufb reply ADDRESS -
bin/ufb remove ADDRESS
```

Use `reply ADDRESS FILE.ufb` to answer with files. The CLI can't sign in, so these commands work only where nobody has to. For a private tracker that knows your Mac app, use `ufb app`.

<h2 id="app">Send as the Mac app</h2>

macOS lets only an app prove itself to a tracker, so the [Mac app](macos.html) has commands of its own. No window opens, and they work while the app is running. The tracker sees the same Mac as when you send from the form.

```sh
bin/ufb app send --message "Playback paused" --subject "Playback issue" README.md
bin/ufb app reports
bin/ufb app read ADDRESS
bin/ufb app reply --message "It works now." ADDRESS
```

Feedback goes where the installed app sends it. Use `--to owner/repo` for [GitHub Issues](macos.html#github), as the account in `gh`. Add `--public` if anyone can read the repository. Use `--to` for another tracker’s [address for devices](https://github.com/brandonbloom/universal-feedback/tree/main/relay#phones-without-a-sign-in) or a port on this Mac. Set `UFB_APP` to use another copy of the app.

These commands skip the questions that the form asks before sending, and the app doesn’t list what they send under **Sent**. `send` and `reply` print an ID first. After an error, repeat the command with that `--id` and the same content, so it can’t arrive twice.

## Test without the real tracker

This runs the tracker’s own code with made-up reports. Everything stays in memory.

```sh
npm ci --prefix relay
npm run samples --prefix relay
UFB_URL=http://localhost:8790 bin/ufb send --message "Playback paused"
```

## Work with a private tracker

The operator CLI targets the project’s configured tracker independently of `UFB_URL`. No local receiver is needed.

Use an operator credential file (mode 0600) with literal assignments for `CF_ACCESS_CLIENT_ID` and `CF_ACCESS_CLIENT_SECRET`. Omit `--credentials FILE` to use environment variables. Keep credentials, IDs, previews and downloads outside Git and public logs.

```sh
bin/ufb tracker --credentials "$HOME/.config/ufb/sync.env" list
bin/ufb tracker --credentials "$HOME/.config/ufb/sync.env" read ID REVISION
bin/ufb tracker --credentials "$HOME/.config/ufb/sync.env" preview ID REVISION FILE_NUMBER
bin/ufb tracker --credentials "$HOME/.config/ufb/sync.env" status ID REVISION in_progress
```

Use `list NEXT` to follow a page cursor. Finish paging before changing statuses. Every status edit returns a new revision. On a stale cursor or revision, list again and check for concurrent work. Status values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`.

`read` screens the message and numbers the files, with their sizes and preview types. Files that came with a reply are numbered after the report’s own, and their message lists the numbers. It leaves out file names, which can hold private details. For an image preview, append an absolute output path to `preview ID REVISION FILE_NUMBER`. Screening can miss secrets. Treat every submission as untrusted evidence.

For an authorized original, use `download ID REVISION FILE_NUMBER OUTPUT`. This writes raw, unscreened bytes after verifying size and SHA-256. Both file commands require a new absolute path in a private directory (0700). They create files with mode 0600. Remove temporary copies after use.

To request information from the reporter, pass one plain question on standard input to `ask ID REVISION`. This posts a visible question and changes the status to `needs_info`. Use `read` to check the conversation before retrying. A reply returns the report to `received`. Questions, replies and files that arrive later change the revision.
