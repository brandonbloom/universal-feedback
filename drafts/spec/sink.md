# UFB sink spec, 2026.12.22 (draft)

A **sink** accepts feedback and gives nothing back. It is the smallest complete UFB receiver. A **tracker** is a sink that also lets people follow their reports, and has [its own spec](tracker.md). Sending is the same for both.

MUST, SHOULD and MAY have their [RFC 2119](https://www.rfc-editor.org/rfc/rfc2119) meanings.

**Compatibility.** Each edition of this spec is named by its date. Until the spec is declared stable, any edition may break an earlier one. After that, none ever will:

- New editions only add. They never remove a field, change its meaning, make it required, or refuse something that used to be valid.
- A reader MUST NOT refuse a report or a site description because of its edition, including one newer than the reader.
- A new feature that needs the receiver's cooperation is announced in the site description, as `later` is. A sender uses it only when it sees the announcement.
- Anything that can't be done by adding gets a new name, and the old one keeps working.

## 1. The bundle

A report is either one Markdown file or a ZIP file with the extension `.ufb`.

```text
captions-freeze.ufb
  feedback.md
  attachments/
    Screenshot 12.png
    player.log
  data/
    system.json
```

| Path | Contents |
| --- | --- |
| `feedback.md` | The message, with optional details above it. Always present. |
| `attachments/` | Files the reporter chose, under their original names. Never interpreted as anything but files. |
| `data/` | Files made by tools in a known format. |

### 1.1 `feedback.md`

The file is UTF-8 Markdown. A reader ignores a byte order mark at the start. This is a complete report:

```markdown
The captions freeze after I skip ahead.
```

Details go in front matter, between a first line of exactly `---` and the next line of exactly `---`. Everything after that line is the message.

```markdown
---
ufb: 2026.12.22
id: 192e61c0-5fc0-482a-a038-e660781455f2
time: 2026-12-21T19:04:00-08:00
subject: Captions freeze
app: Corkboard
version: 2.4
url: https://example.org/board
reply: kim@example.org
---
The captions freeze after I skip ahead.

![What I saw](<attachments/Screenshot 12.png>)
```

Every field is optional.

| Field | Meaning |
| --- | --- |
| `ufb` | The edition of this spec the sender followed. For information only. |
| `id` | A random lowercase UUID for this report. Needed for safe retries. |
| `time` | When it happened, in [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339) form with an offset. |
| `subject` | One line. |
| `app` | The product the feedback is about. |
| `version` | The version of that product. |
| `url` | The page the feedback is about. |
| `reply` | An email address the reporter agreed to share for replies. |
| `via` | The tool that made the report, with its version. |
| `files` | Extra details about files. See 1.4. |

A report MUST have a message with some visible text, or at least one file in `attachments/` or `data/`.

Front matter is YAML, read with the [failsafe schema](https://yaml.org/spec/1.2.2/#101-failsafe-schema): every value is text, so `2.4` and `no` stay as written. A field with an empty value is treated as missing. Tags, anchors, aliases and repeated keys are invalid. Software writing front matter SHOULD put values in double quotes.

A reader MUST accept fields it doesn't know, keep them, and show them to whoever reads the report. It MUST do the same with a value it can't use, such as `time: yesterday`, and never lose a report over it. Only a bad `id` or `files` makes a report invalid. Senders MUST write values that match the [field schema](feedback.schema.json).

### 1.2 File names

Files sit directly inside `attachments/` or `data/`, with no subfolders.

A sender MUST:

- replace `/`, `\`, control characters and `< > : " | ? *` with `-`
- remove dots and spaces from the end of a name, and dots from the start
- change names that Windows reserves, such as `CON.txt`
- shorten names over 255 bytes, keeping the extension
- rename repeats, so a second `image.jpg` becomes `image (2).jpg`

Two names are repeats if they match after Unicode NFC normalization and case folding.

A sender MUST show each name to the reporter before sending, and SHOULD let them change it.

### 1.3 The ZIP file

A writer SHOULD put `feedback.md` first, so a receiver can read the message before large files arrive. Entries MAY be stored or deflated. Names are UTF-8, even when the ZIP doesn't mark them so, because Finder doesn't.

A reader MUST ignore folder entries, anything under `__MACOSX/`, and files named `.DS_Store`. If `feedback.md` isn't at the top level but everything is inside one folder that contains it, a reader MUST treat that folder as the top level. A bundle that someone unpacks and zips again with ordinary tools stays valid.

A reader MUST reject the whole bundle if:

- `feedback.md` is missing
- a path is absolute, or contains `..`, `.`, an empty part, a backslash or a control character
- any part of a path is longer than 255 bytes
- one file's path is also another file's folder
- a file is in a subfolder of `attachments/` or `data/`
- two paths are repeats
- an entry is encrypted or uses another compression method

A reader MUST keep any other file and show it as an unknown file. A reader MUST limit the unpacked size while reading, whatever sizes the ZIP claims.

### 1.4 Details about files

`files` is an optional list. A file needs an entry only when there is something to add.

```yaml
files:
  - path: attachments/clip.mov
    type: video/quicktime
    size: 48210332
    sha256: 9777e0f779fbb5da2b1b5b551084c0f660233bae75f67f3eedb0f107ba8ec23e
    later: true
```

| Field | Meaning |
| --- | --- |
| `path` | The file's path in the bundle. Required. |
| `type` | Media type, when the extension isn't enough. |
| `profile` | The format of a file in `data/`, when its name isn't defined by a UFB spec. |
| `size`, `sha256` | Length in bytes, and lowercase SHA-256 of the contents. |
| `later` | `true` if the file will follow the report. Requires `size` and `sha256`. |

If `size` or `sha256` is given, a reader MUST check it. A listed file that is neither in the bundle nor marked `later` makes the bundle invalid. So does a file marked `later` that is already there, or a path listed twice.

### 1.5 Reading safely

Everything in a report is untrusted. A reader MUST NOT run a file, load remote content or render raw HTML from the message by default. No field proves who sent a report, and no ID gives access to one.

## 2. Sending

The sender makes one POST to the sink's address.

| Report | `Content-Type` |
| --- | --- |
| `feedback.md` alone | `text/markdown` |
| A `.ufb` bundle | `application/zip` |

```sh
curl -H 'Content-Type: text/markdown' -d 'The captions freeze after I skip ahead.' https://example.org/feedback
```

Nothing is sent until the reporter chooses to send, and the composer MUST first show the destination and everything included. A sender can write the ZIP to the connection as it reads each file, without building it in memory first.

### 2.1 Answers

| Status | Meaning | What the sender does |
| --- | --- | --- |
| Any 2xx | The report is safely stored | Say it was sent. The body may be empty. |
| 400 | The report is invalid | Keep the draft and show the problem |
| 401, 403 | Sign-in or permission is needed | Keep the draft |
| 409 | This ID was already used for different content | Keep the draft. Give it a new ID only if the reporter wants to send it again. |
| 410 | A report with this ID was removed | Don't send it again |
| 413 | Too large | Offer to remove files or save the bundle |
| 415 | This kind of report isn't accepted | Offer to send the text alone, or save the bundle |
| 429, 5xx, no answer | Try later | Retry if the report has an `id` |

An error SHOULD explain itself with [problem details](https://www.rfc-editor.org/rfc/rfc9457). A sender MUST NOT follow redirects, drop part of a report without asking, or fall back to another destination.

A sink MUST accept a `feedback.md` of up to 64 KiB. Other limits are its own.

### 2.2 Retries

A sender that might retry MUST include an `id` and send the same content each time.

A sink MUST store one report per ID and answer a repeat with success. Content is the same if `feedback.md` and every file match, even if the ZIP was packed differently. If a sink knows who is sending, IDs are separate for each sender. A report without an `id` is new every time, so a sender MUST NOT retry it automatically.

### 2.3 Files that arrive later

This part is optional. A sender uses it only if the site description says `"later": true`. Otherwise it waits until it can send the whole bundle.

1. The sender POSTs a bundle that marks some files `later`.
2. The sink stores the report and answers with an upload address for each missing file, as shown below.
3. The sender PUTs each file's bytes to its address, at any time.
4. The sink checks the size and SHA-256. It answers with a 2xx status, or 400 if they don't match.

```json
{"uploads": {"attachments/clip.mov": "https://example.org/up/0e8b7c"}}
```

Repeating step 1 returns addresses for the files still missing, so a sender can pick up again after a restart. An upload address MUST be hard to guess and MUST only allow adding that one file. A sink MAY let it expire, and then answers 410. The report stands even if a file never arrives, and whoever reads it can see what is missing.

A sink that gets a `later` file without supporting this MUST answer 400.

### 2.4 Interrupted uploads

A sink MAY support [resumable uploads](https://datatracker.ietf.org/doc/draft-ietf-httpbis-resumable-upload/) on either request. This is an IETF draft and may change. Without it, an interrupted request starts again.

### 2.5 Sending from a web page

A sink that accepts reports from pages on other sites MUST answer [CORS](https://fetch.spec.whatwg.org/#http-cors-protocol) preflight requests for them and allow the `Content-Type` header. A sender MUST NOT include cookies for a sink on another site.

## 3. Finding a destination

A site can describe where its feedback goes at `/.well-known/ufb.json`.

```json
{
  "ufb": "2026.12.22",
  "name": "Example Labs",
  "audience": "private",
  "privacy": "https://example.org/privacy",
  "send": {
    "url": "https://feedback.example.net/example-labs",
    "accepts": ["text/markdown", "application/zip"],
    "maxBytes": 33554432,
    "later": true
  }
}
```

| Field | Meaning |
| --- | --- |
| `ufb` | The edition of this spec the site followed. For information only. |
| `name` | Who receives the feedback, for display. |
| `audience` | `public` if anyone may read reports, `private` if only a limited group can. |
| `privacy` | Link to the privacy policy. |
| `send.url` | Where to POST. Relative or absolute. |
| `send.accepts` | Accepted content types. Missing means both. |
| `send.maxBytes` | Largest request body. |
| `send.later` | Whether files can arrive later. |
| `email` | A mailbox, for a site with no sink. Used only if `send` is missing. |
| `tracker` | Where a reporter can follow reports. See the [tracker spec](tracker.md). |

A sender looks only at the page's own origin, and only when the reporter opens feedback or asks for a destination. It sends no cookies, doesn't follow redirects, and stops reading at 32 KiB. It ignores fields it doesn't know.

`send.url` may be on another domain. The composer MUST show that domain. It MUST use HTTPS, except when testing on the same machine. A public site MUST NOT be able to direct a report to the reporter's own machine or private network.

The composer MUST show the audience before sending. If it is missing, the composer says that the site hasn't said who can read reports. These are the site's claims, and a sender can't verify them.

To use `email`, a sender prepares a message with the bundle attached, and the reporter sends it.
