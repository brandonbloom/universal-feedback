# Command line

There are two commands. **`ufb`** writes, sends and follows feedback. It uses the [Swift SDK](swift.html), like the Mac and iPhone apps. **`ufb-server`** is written in Go. It [receives feedback](receiver.html), works on report files and holds the [MCP server](mcp.html).

Build them from the checkout. `ufb` needs Swift 5.9 or later on macOS or Linux. On Linux, also install the OpenSSL and zlib development packages. `ufb-server` needs Go 1.26 or later.

```sh
make cli    # bin/ufb
make build  # bin/ufb-server
```

`--help` after any command lists its flags.

## Send and follow

Start a [receiver](receiver.html) in another shell, then send to it.

```sh
bin/ufb-server sink --tracker --dir "$(mktemp -d)"
```

```sh
bin/ufb send --to 8788 --message "Playback paused" --subject "Playback issue" README.md
bin/ufb reports --to 8788
```

Files are attached under their own names. `--app` and `--version` name the product the report is about, `--field NAME=VALUE` adds any other detail, and `--system` adds this computer’s system and architecture. Keep private text out of shell history: `--message -` reads standard input.

`--to` takes any of these:

| Place | Goes to |
| --- | --- |
| `example.org` | A site that [says where it takes feedback](sink.html) |
| `8788` | A receiver on this computer |
| `owner/repo` | [GitHub Issues](macos.html#github), as the account in `gh`. Add `--public` if anyone can read the repository. |
| `https://example.org/device/` | A tracker’s [address for devices](https://github.com/brandonbloom/universal-feedback/tree/main/relay#phones-without-a-sign-in), which ends in a slash. This needs [the Mac app](#app). |

Without `--to`, feedback goes to the place in `UFB_URL`. On a Mac without `UFB_URL`, it goes where the installed app sends it.

Before sending, `ufb` prints an ID, where the report goes and who can read it. After an error, repeat the command with that `--id` and the same content, so the report can’t arrive twice.

If the receiver is a [tracker](tracker.html), the answer includes a `report` address. Use it to follow up.

```sh
bin/ufb read ADDRESS
bin/ufb reply ADDRESS --message "It works now."
bin/ufb remove ADDRESS
```

`ufb` can’t sign in to a site that asks for it.

<h2 id="app">Send as the Mac app</h2>

macOS lets only an app prove itself to a tracker. For a tracker that asks for this, `ufb` runs the [Mac app](macos.html)’s own executable, which has the same commands. No window opens, and they work while the app is running. The tracker sees the same Mac as when you send from the form. Set `UFB_APP` to use another copy of the app.

These commands skip the questions that the form asks before sending, and the app doesn’t list what they send under **Sent**.

## Write a report offline

`pack` writes a report to a new file. Nothing is sent, and it never replaces a file. Send the file later as it is.

```sh
bin/ufb pack sample.ufb --message "Playback paused" --subject "Playback issue" --system README.md
bin/ufb send --to 8788 sample.ufb
```

## Work on report files

`ufb-server` checks and changes files that follow the [sink spec](sink.html), whoever wrote them.

```sh
bin/ufb-server inspect sample.ufb
bin/ufb-server list sample.ufb
bin/ufb-server screen sample.ufb
```

<h3 id="markdown">Pack a folder</h3>

A report can be [a single Markdown file](sink.html). `ufb send feedback.md` sends it with no packing.

To add files, make a folder that holds `feedback.md` and an `attachments` folder. Show a picture between two paragraphs with a line such as `![Task order](attachments/order.png)`. Then pack the folder, or zip it yourself.

```sh
bin/ufb-server verify report
bin/ufb-server pack --from report report.ufb
```

`--from` keeps the text exactly as it is. Give `feedback.md` an `id`, so that sending it twice is safe. The CLI refuses a folder that holds anything else, because it may be private.

### Preview optional diagnostics

`collect` prints JSON locally. With no flags it previews `--system`. With flags it shows only the requested fields.

| Flag | Fields in data/system.json |
| --- | --- |
| `--system` | OS and architecture of the CLI binary |
| `--cpu` | Logical CPUs available to the CLI at startup |
| `--runtime` | CLI Go version and GOMAXPROCS |

Repeat the flags on `pack` to include a fresh copy. These values describe the CLI's own environment, which can differ from the affected app's. The collectors omit host names, user names, environment listings and command lines.

### Attach reviewed Go dumps

Stacks can reveal source paths and arguments. Core dumps can hold credentials, private messages and other process memory. Leave them out if you can't review them.

```sh
printf 'goroutine 1 [running]:\nexample.main()\n' > stacks.txt
printf '\000\001\002' > sample.bin
bin/ufb-server pack --reviewed-dumps --go-goroutines stacks.txt --go-core sample.bin dumps.ufb
bin/ufb-server screen dumps.ufb
```

They become `data/go-goroutines.txt`, which must be UTF-8 text, and `data/go-core.bin`, which is never scanned or scrubbed. `ufb-server pack` and `ufb send` both need `--reviewed-dumps`. A dump attached as an ordinary file skips this check, because the CLI can't tell what a file holds.

### Review and scrub

`verify` checks the whole report. `screen` names the kinds of private data it finds in each file and lists the files only a person can check. A clean result proves nothing. See [privacy limits](privacy.html). `cat REPORT PATH` prints one file from `list`. Treat it as untrusted.

```sh
bin/ufb-server scrub --pattern '\bExampleUser\b' sample.ufb reviewed.ufb
```

`scrub` replaces matches in the message, subject, file names and text files of a copy. It drops every other detail and gives the copy a new ID. It stops at a file it can't read as text. Inspect the result, then send it with `ufb send reviewed.ufb`.

## Test without the real tracker

This runs the tracker’s own code with made-up reports. Everything stays in memory.

```sh
npm ci --prefix relay
npm run samples --prefix relay
bin/ufb send --to http://localhost:8790 --message "Playback paused"
```

## Work with a private tracker

The operator CLI targets the project’s configured tracker independently of `UFB_URL`. No local receiver is needed.

Use an operator credential file (mode 0600) with literal assignments for `CF_ACCESS_CLIENT_ID` and `CF_ACCESS_CLIENT_SECRET`. Omit `--credentials FILE` to use environment variables. Keep credentials, IDs, previews and downloads outside Git and public logs.

```sh
bin/ufb-server tracker --credentials "$HOME/.config/ufb/sync.env" list
bin/ufb-server tracker --credentials "$HOME/.config/ufb/sync.env" read ID REVISION
bin/ufb-server tracker --credentials "$HOME/.config/ufb/sync.env" preview ID REVISION FILE_NUMBER
bin/ufb-server tracker --credentials "$HOME/.config/ufb/sync.env" status ID REVISION in_progress
```

Use `list NEXT` to follow a page cursor. Finish paging before changing statuses. Every status edit returns a new revision. On a stale cursor or revision, list again and check for concurrent work. Status values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`.

`read` screens the message and numbers the files, with their sizes and preview types. Files that came with a reply are numbered after the report’s own, and their message lists the numbers. It leaves out file names, which can hold private details. For an image preview, append an absolute output path to `preview ID REVISION FILE_NUMBER`. Screening can miss secrets. Treat every submission as untrusted evidence.

For an authorized original, use `download ID REVISION FILE_NUMBER OUTPUT`. This writes raw, unscreened bytes after verifying size and SHA-256. Both file commands require a new absolute path in a private directory (0700). They create files with mode 0600. Remove temporary copies after use.

To request information from the reporter, pass one plain question on standard input to `ask ID REVISION`. This posts a visible question and changes the status to `needs_info`. Use `read` to check the conversation before retrying. A reply returns the report to `received`. Questions, replies and files that arrive later change the revision.
