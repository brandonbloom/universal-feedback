# Sink spec

Edition 2026.12.22, unstable. The SDKs, apps and receivers in this project use it. Nothing outside does yet, so it can still change.

A **sink** accepts feedback and gives nothing back. It is the smallest complete UFB receiver. A **tracker** is a sink that also lets people follow their reports, and has [its own spec](tracker.md). Sending is the same for both. Neither needs to know who is writing. For one that does, there is the [identity spec](identity.md).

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
| `data/` | Files that answer a named request, such as `player-log.txt`, or have a name defined by a UFB spec. |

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
reply: sam@example.org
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
| `from` | Who the reporter says they are, in their own words, such as `Sam` or `anonymous`. Never proof. See the [From line](identity.md#51-the-from-line). |
| `reply` | An email address the reporter agreed to share for replies. |
| `platform` | Where the product was running: `web`, `ios`, `android`, `macos`, `windows`, `linux` or another word. |
| `os`, `browser`, `device` | The reporter's system, browser and device, such as `iOS 26.1`. |
| `security` | `yes` if the reporter believes this is a security problem. See 3.1. |
| `via` | The tool that made the report, with its version. |
| `files` | Extra details about files. See 1.4. |

A report MUST have a message with some visible text, or at least one file in `attachments/` or `data/`.

Front matter is YAML, read with the [failsafe schema](https://yaml.org/spec/1.2.2/#101-failsafe-schema): every value is text, so `2.4` and `no` stay as written. A field with an empty value is treated as missing. Tags, anchors, aliases and repeated keys are invalid. Software writing front matter SHOULD put values in double quotes.

A reader MUST accept fields it doesn't know, keep them, and show them to whoever reads the report. It MUST do the same with a value it can't use, such as `time: yesterday`, and never lose a report over it. Only a bad `id` or `files` makes a report invalid. Senders MUST write values that match the [field schema](feedback.schema.json).

**Files between paragraphs.** The message can place files among its text, so a reporter can tell a story in pictures. A file has its place where a line holds only an image or link to it, with an empty line or the edge of the message on each side:

```markdown
First I opened the board.

![The board, before](<attachments/Screenshot 12.png>)

Then I moved a card and everything went blank.

[screen recording.mov](<attachments/screen recording.mov>)
```

- A sender uses `![description](<path>)` for pictures and `[name](<path>)` for other files. It puts the path between `<` and `>`, and writes `%`, `#` and `&` in it as `%25`, `%23` and `%26`. In a description it puts `\` before `[`, `]` and `\`.
- A reader decodes `%` codes in the path, then looks for that file in the report. It shows the file there, whichever of the two forms was used, or a placeholder for one that is still to come.
- A sender places each file at most once, and never one that is missing from the report.
- A line that matches no file, repeats one already placed, or sits in a code block is ordinary text. It never makes a report invalid.
- Files the message doesn't place come after it.

The order of the text and files in `feedback.md` is the only record of that order. A composer that can't edit files between paragraphs MUST still keep them where they are.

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
| `profile` | The format of a file in `data/`, when neither its name nor the receiver's form says. |
| `size`, `sha256` | Length in bytes, and lowercase SHA-256 of the contents. |
| `later` | `true` if the file will follow the report. Requires `size` and `sha256`. |

If `size` or `sha256` is given, a reader MUST check it. A listed file that is neither in the bundle nor marked `later` makes the bundle invalid. So does a path listed twice. A file marked `later` may already be in the bundle, and is then an ordinary file.

### 1.5 Reading safely

Everything in a report is untrusted. A reader MUST NOT run a file, load remote content or render raw HTML from the message by default. No field proves who sent a report, and no ID gives access to one. For proof, see the [identity spec](identity.md).

## 2. Sending

The sender makes one POST to the sink's address.

| Report | `Content-Type` |
| --- | --- |
| `feedback.md` alone | `text/markdown` |
| A `.ufb` bundle | `application/zip` |

```sh
curl -H 'Content-Type: text/markdown' -d 'The captions freeze after I skip ahead.' https://example.org/feedback
```

Nothing is sent until the reporter chooses to send, and the composer MUST first show everything included. A sender can write the ZIP to the connection as it reads each file, without building it in memory first.

**Who chooses the destination** depends on whose composer it is:

- An **embedded** composer is part of an app or site. Its owner decides where reports go and how to say so. It SHOULD say who receives the report, and that reports are public if they are.
- A **standalone** composer works for the reporter, like a browser does. A site can suggest a destination, but the reporter decides. The composer MUST show the destination and who can read the report before sending, as section 3 describes.

### 2.1 Answers

| Status | Meaning | What the sender does |
| --- | --- | --- |
| Any 2xx | The report is safely stored | Say it was sent. The body may be empty. |
| 400 | The report is invalid | Keep the draft and show the problem |
| 401 | The receiver needs to know who this is | Keep the draft, and offer to sign in if the sender can. See the [identity spec](identity.md). |
| 403 | This person or device may not send here | Keep the draft and show the reason |
| 409 | This ID was already used for different content | Keep the draft. Give it a new ID only if the reporter wants to send it again. |
| 410 | A report with this ID was removed | Don't send it again |
| 413 | Too large | Offer to remove files or save the bundle |
| 415 | This kind of report isn't accepted | Offer to send the text alone, or save the bundle |
| 429, 5xx, no answer | Try later | Retry if the report has an `id` |

An error SHOULD explain itself with [problem details](https://www.rfc-editor.org/rfc/rfc9457). A sender MUST NOT follow redirects, drop part of a report without asking, or fall back to another destination.

A sink MUST accept a `feedback.md` of up to 64 KiB. Other limits are its own.

### 2.2 Retries

A sender that might retry MUST include an `id` and send the same content each time.

A sink MUST store one report per ID and answer a repeat with success. Content is the same if `feedback.md` and every file match, even if the ZIP was packed differently. Files marked `later` count only by their `sha256`, so a sender can also repeat the whole report with those files in it. If a sink knows who is sending, IDs are separate for each sender. A report without an `id` is new every time, so a sender MUST NOT retry it automatically.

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

### 2.6 Sending by email

A report can go to any email address. The person who gets it doesn't need UFB, or to have heard of it, so the report MUST be an ordinary email.

| Part | Contents |
| --- | --- |
| Subject | `subject`, or the first words of the message |
| Text | The message. Where it places a file, the file's name in square brackets |
| After the message | The details the reporter chose to include, one to a line, such as `Version: 2.4`. Never `ufb`, `id`, `files` or `via`. A `from` name goes here too, as `From: Night shift`. |
| Attachments | Every file in `attachments/` and `data/`, under its own name, except [comments](#5-comments-on-files-and-pages) |
| Last line | Optionally, one short line that mentions UFB, with a link |

```text
To: sam@example.org
Subject: Captions freeze

The captions freeze after I skip ahead.

[Screenshot 12.png]

It happens every time.

App: Corkboard
Version: 2.4

Sent with UFB: https://ufb.brandonbloom.name/
```

- The sender MUST NOT attach a `.ufb` file unless the reporter asks for one. Most people can't open it, and it would hide the pictures.
- The line about UFB is part of what the reporter reviews, and they can remove it. Nothing else in the email mentions UFB.
- A sender MAY add an HTML version of the text that shows pictures in their place.
- The email comes from the reporter's own account. The composer MUST say that the recipient will see that address.
- A composer that hands the email to a mail app MUST NOT say that it was sent, unless the mail app says so. If it can't hand over the files, it MUST name the ones the reporter still has to attach.
- Mail services limit size, often to about 20 MB. The composer SHOULD warn about a larger report before the reporter sends it.

## 3. Finding a destination

A site can describe where its feedback goes at `/.well-known/ufb.json`.

```json
{
  "ufb": "2026.12.22",
  "name": "Example Labs",
  "visibility": "private",
  "privacy": "https://example.org/privacy",
  "send": {
    "url": "https://feedback.example.net/example-labs",
    "accepts": ["text/markdown", "application/zip"],
    "maxBytes": 33554432,
    "later": true
  },
  "form": [
    {"fields": [{"name": "version", "label": "Version"}]}
  ]
}
```

| Field | Meaning |
| --- | --- |
| `ufb` | The edition of this spec the site followed. For information only. |
| `name` | Who receives the feedback, for display. |
| `visibility` | Who can read reports: `public` or `private`. See 3.2. |
| `privacy` | Link to the privacy policy. |
| `send.url` | Where to POST. Relative or absolute. |
| `send.accepts` | Accepted content types. Missing means both. |
| `send.maxBytes` | Largest request body. |
| `send.later` | Whether files can arrive later. |
| `form` | What the receiver would like to know. See section 4. |
| `email` | A mailbox, for a site with no sink. Used only if `send` is missing. |
| `security` | Where to report a security problem privately: an email address or an `https` web page. See 3.1. |
| `tracker` | Where a reporter can follow reports. See the [tracker spec](tracker.md). |
| `identity` | Whether the receiver would like to know who is writing, or has to. See the [identity spec](identity.md). |

A sender looks only at the page's own origin, and only when the reporter opens feedback or asks for a destination. It sends no cookies, doesn't follow redirects, and stops reading at 32 KiB. It ignores fields it doesn't know.

A site SHOULD send `Access-Control-Allow-Origin: *` with this file. Without it, a composer that runs in a web page can't read the description.

`send.url` may be on another domain. A standalone composer MUST show that domain. The address MUST use HTTPS, except when testing on the same machine. A public site MUST NOT be able to direct a report to the reporter's own machine or private network.

A standalone composer MUST show who can read the report before sending, as 3.2 describes. Everything in a description is the site's claim, and a sender can't verify it.

To use `email`, a sender follows section 2.6.

**Destinations that haven't adopted UFB.** A standalone composer SHOULD accept a web address or an email address from the reporter. An email address always works. If a website has no description, the composer says so, and offers to send an email or save the report.

**Other ways to find and reach someone.** [Finding a recipient](destinations.md) and delivering to them are separate. A standalone composer can support any of these ways, and others:

| Job | Ways |
| --- | --- |
| Find a recipient | An address the reporter typed, `ufb.json`, `security.txt`, a project's page on a code host |
| Deliver the report | Send it to a sink, write an email, open a web page with the report ready to copy |

Whatever it supports, it SHOULD let the reporter type an email address and save the report, so there is always a way to send.

### 3.1 Security problems

Publishing a security problem before it is fixed can harm other people. A reporter who finds one needs a private way to reach the right person. This section is optional for composers, and helps them offer one.

A composer MAY let the reporter say that a report is about a security problem. The choice adds `security: yes` to the report, or the line `Security: yes` to an email. It never sends anything, and the reporter can undo it. A composer SHOULD also offer it when it warns that a report will be public.

The field is the reporter's opinion. It doesn't prove anything, and it doesn't make a report private: a receiver that doesn't know the field shows it like any other. So the composer finds a private destination first, and never relies on the receiver to hide the report.

**Where it goes.** A standalone composer uses the first of these that applies:

1. An email address the reporter typed.
2. The first usable contact in the site's [`security.txt`](https://www.rfc-editor.org/rfc/rfc9116), if the composer can read it.
3. `security` in the site description.
4. The site's usual destination, if its `visibility` is `private`. The composer says that the site names no security contact.
5. Nowhere yet. The composer suggests writing to the owner to ask for a private contact, without the details. The reporter can type an address or save the report.

A contact is a claim by the site, as in the rest of this section. The composer shows it before anything is sent. For an email address it follows section 2.6. For a web page it opens the page only when the reporter asks, and offers the report to copy or save. It MUST NOT put the report in the page's address.

If the reporter picks a public destination anyway, the composer MUST warn them before sending, every time. An embedded composer follows its owner's settings, and SHOULD use a separate security contact if the owner gives one.

**Reading `security.txt`.** The file is at `/.well-known/security.txt` on the page's own origin. It says nothing about other hosts, including subdomains. The rules for fetching the site description apply here too: no cookies, no redirects and at most 32 KiB. A composer fetches it only after the reporter says that the report is about security.

- Read lines of the form `Name: value`, and ignore the case of the name. Skip every other line, including comments and signatures.
- `Contact` can appear several times, with the preferred one first. Use the first `mailto:` address or `https:` page. A bare email address counts too, because it is a common mistake. Use a `tel:` number only if there is nothing else, and just show it.
- Offer the links in `Policy` and `Encryption` to the reporter if they are `https:`.
- If `Expires` has passed, say that the contact may be out of date, and still offer it.
- Never refuse the file for a mistake elsewhere in it.

A browser lets a web page read another site's `security.txt` only if that site sends `Access-Control-Allow-Origin`. If it can't be read, the composer carries on with `security` in the site description, and offers a link to the file.

**Handling one.** A sink or tracker that knows the field SHOULD:

- keep the report out of any public list until a person decides otherwise
- make it stand out to whoever reads reports
- not pass it to an outside service, such as an AI model, unless a person decides to

A composer SHOULD leave these reports out of any history it keeps.

### 3.2 Who can read a report

**Visibility** is who can read a report once it is sent. A site states it in the field of the same name. This section is about people. What else happens to a report, such as how long it is kept or which services process it, belongs in the privacy policy.

| Visibility | What the site says | What it means |
| --- | --- | --- |
| Private | `"visibility": "private"` | Only people the receiver has chosen can read it, such as a support team, a company or a household. |
| Public | `"visibility": "public"` | Anyone can read it, or anyone who signs up. |
| Not stated | Nothing, or a value the sender doesn't know | The reporter can't tell. |

- If a stranger could get in by making an account, joining or paying, the visibility is public. A login proves nothing by itself.
- Private doesn't mean secret, or limited to the people who answer feedback. A composer MUST NOT promise more than the table does.
- Visibility covers the whole report: the message, every detail and file, and later replies. A site that publishes only part of its reports is still public.
- An [email](#26-sending-by-email) has no visibility to state. It goes to whoever reads that address.
- A sender that delivers by another way MAY use what it knows about the service. For example, issues in a public repository are public. Otherwise the visibility is not stated.

**What a composer does.** This is for a standalone composer. An embedded one follows its owner's settings, as section 2 says.

- It shows the visibility beside the destination before sending. A symbol is enough, if the reporter can open it to read what it means and a screen reader says it.
- Before a report goes somewhere public or not stated, it MUST say so in words and let the reporter go back. It MAY offer to trust the destination from then on, and then not ask again.
- Trust counts only for the same destination, `send.url` and visibility. If any of them changes, it asks again. The same goes for any other remembered choice to share something, such as a log.
- When the reporter returns to a saved draft, it SHOULD read the site description again before sending, because the visibility may have changed.

**What a receiver does.**

- It MUST NOT let more people read a report than the visibility it stated when the report arrived, unless the reporter agrees. A site that turns public keeps its earlier private reports private. Making a report less visible is always fine.
- If it publishes reports, it SHOULD leave out the `reply` address, and any [account or device](identity.md) it verified. A sender can't know that, so it treats them as public too.
- It SHOULD keep reports marked `security: yes` private, as section 3.1 describes, whatever its usual visibility.

## 4. Asking for details

A receiver can ask for details with a **form**: a list of groups of fields. A site puts it in `form` in its description. An embedded composer can get the same list from the app's own code, and then uses that one instead of the site's.

```json
[
  {
    "label": "Where it happened",
    "fields": [
      {"name": "platform", "label": "Platform", "options": ["web", "ios", "android"]},
      {"name": "browser", "label": "Browser", "when": {"platform": ["web"]}},
      {"name": "version", "label": "Version"}
    ]
  },
  {
    "label": "Playback",
    "when": {"app": ["Player"]},
    "fields": [
      {"name": "steps", "label": "What did you do just before?", "multiline": true},
      {
        "name": "player-log",
        "label": "Player log",
        "why": "Shows why playback stopped. It lists the titles you watched.",
        "file": ["text/plain"],
        "important": true
      }
    ]
  }
]
```

A form MUST match the [form schema](form.schema.json). A group has `fields`, and optionally `label` and `when`. A field has:

| Field | Meaning |
| --- | --- |
| `name` | Where the answer goes. Required. Letters, digits, `-` and `_`, starting with a letter. Not `ufb`, `id` or `files`. |
| `label` | What the reporter sees. Required. |
| `why` | One line on why it helps, or what is private in it. |
| `value` | An answer the app or site already knows. |
| `options` | Answers to choose from. |
| `multiline` | `true` for a longer answer. |
| `file` | Asks for a file, and lists the media types that fit, such as `image/*`. |
| `important` | `true` to ask again at Send if the reporter hasn't decided. |
| `when` | Shows the field only for certain answers. |

A text answer becomes a front matter field with that name. A file answer goes in `data/`, named after the field with its own extension, such as `data/player-log.txt`. The message can place it like any other file. Names from section 1.1 keep their meaning, so asking for `version` fills the usual `version`.

**Everything is optional.** A sender MAY ignore the form. A sink MUST NOT refuse a report because an answer is missing or unexpected.

**Dependent fields.** `when` names other fields and the answers that count. It applies if each named field has one of its listed answers, compared exactly. It sees details already in the report, such as `app`, and fields earlier in the form. A field that isn't shown has no answer, so fields that depend on it aren't shown either. If a change hides a field, its answer isn't sent. The composer SHOULD keep it in case the reporter changes back.

**Implied answers.** A field is implied when its answer comes from `value`, or from what the composer knows, such as the browser. `value` wins if both exist. The composer SHOULD collapse implied fields into one line, such as "Web, Safari 26.1, version 2.4". The reporter can open it, and change or remove each answer. A file is never implied.

**Suggestions.** A file that an app or composer offers is a suggestion until the reporter includes it. So is a known answer to an `important` field. An undecided suggestion is never sent.

**Important fields.** If the reporter hasn't answered or declined an important field when they choose Send, the composer asks once, about all of them together:

- It names each one, shows `why`, and lets the reporter look at what would be sent.
- Including it and leaving it out are equally easy, and neither is chosen for them.
- After that, the report goes. Leaving everything out never stops it, and the report doesn't say what was declined.

If an important field wants a file and none is on offer, a file the reporter already attached counts as an answer when its type fits.

A composer shows labels and other text from a form as plain text. It skips a group or field it can't use, and any repeat of a name, without giving up on the rest. When a draft moves to another destination, the composer uses the new form. It keeps the answers the reporter gave and shows any that the new form doesn't ask for.

## 5. Comments on files and pages

A comment can point at a spot in a picture, a moment in a video or a part of a web page. A composer that supports this puts the comments in `data/annotations.json`.

```json
{
  "comments": [
    {
      "comment": "The label hides the selected language.",
      "file": "attachments/Screenshot 12.png",
      "region": {"x": 0.25, "y": 0.6, "width": 0.3, "height": 0.08}
    },
    {
      "comment": "It freezes here.",
      "file": "attachments/clip.mov",
      "time": {"start": "00:12.5"}
    }
  ]
}
```

It MUST match the [annotations schema](annotations.schema.json). Each comment has a `comment` and at least one of `file` and `page`:

| Field | Meaning |
| --- | --- |
| `comment` | What the reporter wrote, as plain text. |
| `file` | The path of a picture, video or recording in the report. |
| `region` | A point, or a rectangle with `width` and `height`. Each number is a fraction of the picture as it is displayed, measured from the top left. |
| `time` | A moment, or a range with an `end`, from the beginning of the recording. |
| `page` | A place on a web page: a `selector`, a `quote` or a point in the `viewport`, and optionally the page's `url` and `frame`. |

- A `region` or `time` needs a `file`. A picture has no `time`, and a sound recording has no `region`.
- Times are seconds (`2.5` or `2.5s`), whole milliseconds (`2500ms`) or a clock (`00:02.5`). A range ends after it starts, and leaves out the end itself.
- A comment about a file that isn't there keeps its text. A reader shows it without a place, and never guesses another file.
- A reader treats the page details as untrusted. It doesn't open the address or run the selector.
- An email has the comments as text below the message instead, such as "Screenshot 12.png, near the top left: The label hides the selected language." It leaves out `annotations.json`.

## 6. Reading an email as a report

This part is optional, and new enough that the details may change.

People will email feedback whether or not anyone has set up a sink. A reader MAY treat an email, or a saved `.eml` file, as a report. A mailbox then becomes the simplest receiver there is, and what arrives there can move into other tools later. This is section 2.6 in reverse, but it works for any email, however it was written.

An email is not a bundle. This section says how to turn one into a bundle.

| In the email | In the report |
| --- | --- |
| `Subject` | `subject` |
| Text | The message |
| Attachments | Files in `attachments/`, with names made safe as in section 1.2 |
| `Reply-To`, or else `From` | `reply` |
| The name in `From`, if it has one | `from`, unless the details below give one |
| `Date` | `time`. It is when the email was written, the closest there is. |
| `Message-ID` | `id`: the [version 5 UUID](https://www.rfc-editor.org/rfc/rfc9562#name-uuid-version-5) of its [`mid:` address](https://www.rfc-editor.org/rfc/rfc2392) in the URL namespace, so reading the same email twice gives the same report |

**The text.** Use the plain text part if there is one. For an email with only HTML, turn it into text, keep the words of links along with their addresses, and load nothing from the network. A sender's HTML is never shown as it is.

**Pictures in the text.** A picture inside the HTML goes at that point in the message, as in section 1.1. In plain text, so does a file whose name stands alone on a line in square brackets, such as `[Screenshot 12.png]`. A picture the text doesn't place comes after it.

**Details.** Section 2.6 writes details as lines such as `Version: 2.4`. A reader takes the last paragraph as details if every line has that form and at least one names a field from section 1.1. Otherwise it is part of the message. It drops the line about UFB. The person writing doesn't have to follow any of this.

**Quotes and signatures.** A reader keeps them, because guessing wrong would lose someone's words. It MAY show quoted lines and everything after a `-- ` line folded.

**Who sent it.** Anyone can write any address in `From`. A reader MUST NOT treat it as proof of who sent the report, or show a private report to that address, unless the mail server has verified it, for example with [DMARC](https://www.rfc-editor.org/rfc/rfc7489).

**Other details:**

- A reader MUST keep the original email, so nothing is lost if it reads something badly.
- An attached `.ufb` is an attachment like any other. A reader SHOULD offer to open it as a report of its own.
- Automatic replies and bounces aren't feedback. A mailbox reader SHOULD leave out email with an `Auto-Submitted` header other than `no`.
- An email that answers another one is a new report. A tracker MAY use `In-Reply-To` to add it to the report it answers.
- A sink that accepts emails over HTTP lists `message/rfc822` in `send.accepts`. No sink has to.
