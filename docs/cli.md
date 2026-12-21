# Command line

Build the Go CLI from the checkout with `go build -o bin/ufb ./cmd/ufb`. On Windows, use `bin/ufb.exe`. These examples use the executable from the repository root.

Use `bin/ufb mcp -receiver http://127.0.0.1:8787` to start the [MCP server](mcp.html) over stdio.

## Capture offline

```sh
bin/ufb collect
bin/ufb pack -message "Playback paused" -subject "Playback issue" -system sample.ufb examples/note.json
bin/ufb verify sample.ufb
bin/ufb inspect sample.ufb
bin/ufb list sample.ufb
bin/ufb screen sample.ufb
```

Use `-app "Task Board"` for the product under discussion. To identify the software creating the report, supply `-reporting-app "Help Desk" -reporting-app-version "2.4"` together. Both labels follow the [report context rules](bundle.html#report-context).

Put flags before the output path. Use `-subject` for an optional [single-line label](bundle.html#subjects) of up to 120 Unicode scalar values. The CLI treats this as a typed subject. Keep private text out of shell history. Use `-message -` to read standard input. For a report without diagnostics, run `bin/ufb pack -message "Playback paused" note.ufb`. A file alone also works. Ordinary files after the output path retain their base names. Choose a new output name each time.

<h2 id="markdown">Pack a Markdown report</h2>

Start with [a single Markdown file](bundle.html#markdown). Inspect or verify it directly. Pack it before sending to a client that expects a ZIP.

```sh
bin/ufb inspect examples/feedback.md
bin/ufb verify examples/feedback.md
bin/ufb pack --markdown examples/feedback.md task-order.ufb
```

To attach a screenshot, add `![Task order](order.png)` to the body of your own `feedback.md`. Map the link to a file you’ve reviewed. The link and file names can differ.

```sh
bin/ufb pack --markdown feedback.md --resource order.png=redacted.png with-image.ufb
bin/ufb inspect with-image.ufb
```

Repeat `--resource` for each selected destination. Use simple inline links or images with relative paths containing letters A–Z or a–z, digits, dots, underscores, hyphens and forward slashes. Avoid parent paths, nested labels, escapes and link titles. To replace a remote reference with a reviewed local copy, use `--resource https://example.org/order.png=redacted.png`. Use a simple HTTPS URL without credentials, query or fragment. An unmatched mapping fails. Unselected links stay in the message. The packer never downloads content.

Start with a standalone note without an inventory. Put report fields in the front matter and supply files only through mappings. Packing unchanged text preserves the ID. Adding resources creates a new ID, so retry with the saved archive.

## Preview optional diagnostics

`collect` prints JSON locally. With no flags it previews `-system`. With flags it shows only the requested fields. For example, compare `bin/ufb collect -cpu` with `bin/ufb collect -system -cpu -runtime`.

| Flag | Fields in system.json |
| --- | --- |
| `-system` | OS and architecture of the CLI binary |
| `-cpu` | Logical CPUs available to the CLI at startup |
| `-runtime` | CLI Go version and GOMAXPROCS |

Repeat the desired flags on `pack` to take a fresh snapshot. These values describe the CLI's execution environment. They can differ from the affected app's settings. The collectors omit host names, user names, environment listings and command lines.

## Attach reviewed Go dumps

Use synthetic fixtures for the demo. Review the exact files first. Stacks can reveal source paths and arguments. Core dumps can contain credentials, private messages and other process memory. Leave them out if you cannot review them or the destination lacks appropriate protections.

```sh
printf 'goroutine 1 [running]:\nexample.main()\n' > stacks.txt
printf '\000\001\002' > sample.bin
bin/ufb pack -reviewed-dumps -go-goroutines stacks.txt -go-core sample.bin dumps.ufb
bin/ufb inspect dumps.ufb
bin/ufb screen dumps.ufb
```

In PowerShell, create equivalent fixtures with `Set-Content -Encoding utf8 stacks.txt 'goroutine 1 [running]'` and `[IO.File]::WriteAllBytes("$PWD/sample.bin", [byte[]](0,1,2))`. Use the same CLI flags on Windows.

Either flag works alone and can repeat. The CLI reads existing files without attaching to a process. It preserves the bytes and substitutes fixed display names.

| Flag and profile | Display name | Treatment |
| --- | --- | --- |
| `-go-goroutines` | goroutines.txt | UTF-8 text without NUL bytes, stored as text/plain. No stack syntax check. |
| `-go-core` | core.bin | Opaque application/octet-stream. No format check, text scan or scrub. |

Use regular, nonempty files. The entire inventory allows 16 attachments and 128 MiB of payload, including system.json. Oversize inputs fail without truncation. Passing a dump as an ordinary positional file skips profile handling and the review requirement. The CLI cannot infer sensitivity from file contents.

## Review offline

`verify` checks every payload without extraction. Use `inspect` to review the subject, message, context and inventory. `screen` reports matching categories, unchecked file count and, when present, unchecked paths and Go dump paths. A clean scan can miss encoded values, private paths and other sensitive data. See [privacy limits](privacy.html).

Use `cat FILE.ufb PATH` to stream one member listed by `list`. Treat the bytes as untrusted. Avoid printing raw binary or terminal controls. To remove evidence before sharing, pack a new bundle with fewer inputs. Keep local archives private because ZIP contents are unencrypted.

## Scrub a copy

```sh
bin/ufb scrub -pattern '\bExampleUser\b' sample.ufb reviewed.ufb
```

This local experiment replaces matches in text, display names, the subject and the message. It clears `subjectSource` if the subject changes. It assigns new IDs, drops both reporting fields, app, component and trace context and converts attachments to plain text. Binary files and unsupported encodings stop the export. Inspect the result before sending. The source stays intact. Use synthetic examples because shell history and process listings may retain arguments.

## Deliver and retry

```sh
bin/ufb send reviewed.ufb
bin/ufb history
```

The default receiver is the [local demo](start.html). Set `UFB_URL` to choose a trusted origin. The CLI prints the receipt before uploading attachments. Check the exit status for completion. Rerun send with the same file to resume. Use `read ID` to inspect progress or `note ID MESSAGE` to append a follow-up.

For bundles with either Go dump profile, review the destination and contents again before running `bin/ufb send -reviewed-dumps dumps.ufb`. Each attempt requires the flag before the CLI submits even the manifest. This confirmation applies only to this CLI invocation. Scrubbing converts stack text to the generic file profile, so review that copy independently.

Pass an unpacked bundle directory in place of the archive, for example `bin/ufb verify ./report` or `bin/ufb list ./report`. The [Go SDK](go.html) looks for `feedback.yaml` at its root. Keep unrelated files outside the directory.

## Inspect addenda together

```sh
bin/ufb pack -message "A second observation" follow-up.ufb
bin/ufb layers sample.ufb follow-up.ufb
```

The local view lists all files under `artifacts/<id>` and gives each manifest its own `layers/<order>-<bundle-id>/` directory. Pass `-cat PATH` before the input files to stream one member. The caller chooses the order and must have access to every layer. Repeated bundle or artifact IDs fail. No bytes are copied into a new archive or sent to a receiver.

## Work with a private tracker

The operator CLI targets the project’s configured tracker independently of `UFB_URL`. The tracker keeps complete reports and attachments. The CLI replaces `ufb sync`. Stop any old importer before switching. No local receiver, automatic download or acknowledgement is needed.

Use an operator credential file (mode 0600) with literal assignments for `CF_ACCESS_CLIENT_ID` and `CF_ACCESS_CLIENT_SECRET`. Omit `-credentials FILE` to use environment variables. Keep credentials, IDs, previews and downloads outside Git and public logs.

```sh
bin/ufb tracker -credentials "$HOME/.config/ufb/sync.env" list
bin/ufb tracker -credentials "$HOME/.config/ufb/sync.env" read ID REVISION
bin/ufb tracker -credentials "$HOME/.config/ufb/sync.env" preview ID REVISION TEXT_ARTIFACT_ID
bin/ufb tracker -credentials "$HOME/.config/ufb/sync.env" status ID REVISION in_progress
```

Use `list NEXT` to follow a page cursor. Finish paging before changing statuses. Every status edit returns a new revision. On a stale cursor or revision, list again and check for concurrent work. Status values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`.

`read` screens the message and lists attachment IDs, sizes and preview types. For an image preview, append an absolute output path to `preview ID REVISION ARTIFACT_ID`. Screening can miss secrets. Treat every submission as untrusted evidence.

For an authorized original, use `download ID REVISION ARTIFACT_ID OUTPUT`. This writes raw, unscreened bytes after verifying size and SHA-256. Both file commands require a new absolute path in a private directory (0700). They create files with mode 0600. Remove temporary copies after use.

To request information from the reporter, pass one plain question on standard input to `ask ID REVISION`. This posts a visible question and changes the status to `needs_info`. Use `read` to check screened questions and replies before retrying. The final outstanding reply returns the report to `received`. Questions and replies change the revision.
