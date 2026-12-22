# Universal Feedback Bundle

**Being replaced.** The [sink spec](sink.html) is the new format. This page describes what the SDKs, apps and receivers use until they move to it.

This is the format at rest. A [report builder](builder.html) can [send fields and files directly](delivery.html) without ever writing a bundle. The [manifest schema](spec/2026.12.20/manifest.schema.json) and the constraints below apply together. Try a [one-sentence example](note.json) or a [video declaration](video.json) with an illustrative digest.

A suggested filename can come from the subject. For example, “Video freezes!” becomes `video-freezes.ufb`. With no usable subject, the exporter falls back to its default name. Renaming the file leaves the report ID unchanged. Check the filename before sharing a sensitive subject.

<h2 id="markdown">A single Markdown file</h2>

For a text report, the whole bundle can be one file named `feedback.md`. The YAML front matter holds the metadata. Write the message below it.

```markdown
---
$schema: "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/feedback.schema.json"
id: "eadfdbd3-230e-42b1-a535-d5097c98558c"
subject: "Task order resets"
---
I moved **Buy milk** to the top. After a refresh it was last again.
```

The [front matter schema](spec/2026.12.20/feedback.schema.json) checks the header alone. When packing, replace its `$schema` with the manifest schema URL and put the body in `message`. Validate the combined report before writing it. This change of representation preserves the report ID.

Use UTF-8. The first line and the first subsequent line containing exactly `---` enclose the front matter. LF and CRLF are both valid. Apply the [YAML rules](bundle.html#encoding) below. Omit `message` from the header. Everything after the closing line becomes `message`, including blank lines, later horizontal rules and any final newline. A heading stays part of the message. Use `subject` for the subject.

The [Go CLI](cli.html#markdown) can turn this file into a ZIP for other clients. The ZIP uses `feedback.yaml` with the body in `message`. The same [manifest schema](spec/2026.12.20/manifest.schema.json) applies to the combined fields. Both the header and the encoded ZIP manifest must fit the manifest limit.

### Packaging linked files

A link is a reference. Opening or receiving a bundle never authorizes reading a file, fetching a URL or executing HTML. Render the body as text by default. A rich viewer must disable active content and automatic remote loads.

1. Select the links to include and supply the reviewed bytes for each target. For a remote image, save a local copy first. Leave ordinary links in the text. Check the URLs themselves for private information.
2. Give each included file an artifact UUID. Record its name, media type, size and digest in the inventory. Store its bytes under `artifacts/<uuid>`.
3. Replace the selected destinations with those archive paths. Keep the link text or image description. For example, `![Task order](order.png)` becomes `![Task order](artifacts/ad5c44ec-39ed-422d-811d-cdd884676870)`.
4. Check the rewritten message and every file against the bundle limits. Fail if a selected resource is missing. Assign a new report ID when the content changes. Keep the resulting ZIP for retries.

A Markdown file with an explicit inventory needs the declared bytes to be complete. A text-only file needs no companion directory. The ZIP and HTTP representations carry the same report fields.

<h2 id="placed-media">Pictures inside the message</h2>

A reporter can tell a story in steps, with a picture after each one. The message holds the order. Each placed picture is a Markdown image in its own paragraph. A video is an ordinary Markdown link in its own paragraph. Readers accept either form.

```markdown
I searched for “garden” and got one task.

![Before.png](artifacts/ad5c44ec-39ed-422d-811d-cdd884676870)

Then I sorted by title and the search was gone.
```

- The target is `artifacts/` and the lowercase UUID of an attachment in the same report. The description is its filename, with `\`, `[` and `]` escaped by a backslash.
- Place each attachment at most once. List attachments that the message doesn’t place after it.
- Show a reference to an unknown attachment as text. Never fetch it.

A reader that shows the message as plain text still keeps the words and filenames in order.

## Minimal ZIP manifest

```yaml
$schema: "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"
id: "192e61c0-5fc0-482a-a038-e660781455f2"
message: "Can I reorder tasks?"
```

A producer MUST assign a fresh UUID for new content. A single attachment is enough without a message. No subject, category, contact details or reproduction steps are required.

- `$schema` identifies the format and draft by its exact URL. Match it locally without fetching it. Readers may accept the legacy `ufb` date alone. Reject a document with both keys.
- `id` identifies this report. Keep it for retries of unchanged content. Give a scrubbed copy a fresh ID. See the [proposal for shorter tracking references](review.html#identifiers).
- `message` holds the reporter’s words. It can span lines and must include non-whitespace text when supplied. For example, `"I dragged a task to the top. It moved back after refresh."`

<h2 id="report-context">Report context</h2>

Suppose someone uses Help Desk to report a problem in Task Board. This complete report names both apps. A standalone reporter can also send feedback about an unnamed product.

```yaml
$schema: "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"
id: "e878639d-4329-4612-8b40-7555fb453649"
message: "Dragging a task to the top works until I refresh."
app: "Task Board"
component: "Today list"
traceId: "0123456789abcdef0123456789abcdef"
reportingApp: "Help Desk"
reportingAppVersion: "2.4 (108)"
```

- `app` names the product under discussion. `component` narrows the problem to a screen, feature or service. Both are optional.
- `traceId` can help the operator find the corresponding request in a trace. Omit it when there is no relevant trace or sharing it would reveal private context.
- `reportingApp` names the software that created the report. `reportingAppVersion` identifies its release or build so maintainers can investigate problems such as missing screenshots. In the [standalone feedback](model.html#feedback-entry) example above, Help Desk prepares a report about Task Board. With an embedded composer, Task Board could appear in both fields.

Include both reporting fields or omit both. Each must contain 1–120 Unicode scalar values, including a non-whitespace character, with no carriage return or line feed. Use strings even for numeric versions. Screen both values for sensitive text and avoid device or account identifiers. Treat these labels as unverified claims.

The pair travels together in YAML, JSON and multipart forms. Reports without it remain valid. Upgrade strict readers and receivers before sending these fields because older implementations may reject unknown keys.

<h2 id="subjects">Subject</h2>

The **Subject** field maps to `subject` in the manifest and to the subject line for [email delivery](delivery.html#email-delivery). A subject alone cannot satisfy the requirement for a message or an attachment. For example, a client can add these top-level fields to the minimal manifest before assigning its ID.

```yaml
subject: "Task reordering"
subjectSource: "generated"
```

- `subject` must contain 1–120 Unicode scalar values, including at least one non-whitespace character. Carriage returns and line feeds are forbidden.
- `subjectSource` requires a subject. Its only allowed value is `generated`, for an unedited AI suggestion. Omit the field for typed or edited subjects. Clearing the subject removes both fields.
- The same fields travel in [delivery](delivery.html) and offline exports. Screen subjects alongside messages. Treat both as untrusted text.

## Portable archive

Use a stored ZIP with extension `.ufb`. The root contains one UTF-8 `feedback.yaml`. Each attachment has one entry named `artifacts/<uuid>` with its lowercase UUID. Use display names only as labels. Reject extra entries, duplicate paths, encrypted entries, compression and explicit directory entries.

Keep common metadata at the top level. The only collection is an optional list of flat attachment records. Each record points to the actual evidence by ID. Store structured diagnostics inside the files. For example, a report with just a three-byte log containing `abc` has this manifest.

```yaml
$schema: "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"
id: "eadfdbd3-230e-42b1-a535-d5097c98558c"
artifacts:
  - id: "ad5c44ec-39ed-422d-811d-cdd884676870"
    name: "sample.log"
    mediaType: "text/plain"
    profile: "file"
    source: "Task Board export"
    size: 3
    sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
```

The `artifacts` list is the inventory. Each entry describes one file.

- `id` identifies the attachment within the report. The example stores the three bytes at `artifacts/ad5c44ec-39ed-422d-811d-cdd884676870`.
- `name` is a display label such as `sample.log`. Never use it as an extraction path.
- `mediaType` describes the bytes using a lowercase MIME type without parameters, such as `text/plain` or `image/png`.
- `profile` optionally identifies a collector format. It defaults to `file` for ordinary attachments. `source` optionally labels where the file came from, such as a particular export tool.
- `size` counts bytes. `sha256` lets a reader verify the payload. Adding even one trailing newline to `abc` changes both values.

<h3 id="encoding">Encoding and directory layout</h3>

For interoperability, writers use one field per line, keys as shown, two spaces before the list marker and four before subsequent fields. Use double-quoted strings with JSON escapes and positive decimal integers for byte counts. Omit absent values. An empty inventory may be written as `artifacts: []`. Disallow duplicate keys, tags, aliases, anchors and multiple documents. Apply [JSON Schema](spec/2026.12.20/manifest.schema.json) to the decoded data. The [resumable HTTP method](delivery.html#resumable) uses the same declaration encoded as JSON.

An unpacked bundle has the same layout. Look for `feedback.yaml` at the directory root, then verify the declaration and exact set of regular files under `artifacts/`. Never infer consent to include extra files from their presence. The [Go CLI](cli.html) accepts either form.

The archive is complete. In a resumable transfer the declaration may arrive ahead of its attachments.

## Limits and integrity

- Manifest up to 128 KiB, with a message of at most 16,384 characters.
- Up to 16 artifacts with distinct UUIDs and nonzero sizes. Total evidence up to 128 MiB.
- Each artifact declares name, mediaType, size in bytes and lowercase SHA-256 hex over the exact bytes. Digests detect corruption and do not authenticate a reporter.
- Names, media types, profiles and optional app, component and source labels are at most 128 characters each. A traceId is a 32-character lowercase hex correlation hint. Never use one to grant access.
- Receivers reject undeclared fields under this draft. Independent implementations should compare decoded UUID values, ignore JSON member ordering and treat missing defaults like their schema values.

## Collector data

The root manifest and `artifacts/<uuid>` paths belong to the bundle format. Collectors store their data inside those artifacts. A [collector profile](profiles.html) can specify a JSON schema, a text convention or a binary format. Preserve unknown profiles as opaque bytes. For a concrete example, inspect the [catalog](spec/profiles.json).

[Annotations](annotations.html) are separate artifacts that attach comments to media or a browser selection.

## Archive capabilities

Every complete archive supports offline inspection, listing individual artifacts and checking integrity. Readers can open a single payload without extracting its neighbors. The [Go SDK](go.html) also supports a local view over multiple bundles. A layer adds evidence without changing earlier files. Layer order and links between submissions are outside the wire draft.

## Why ZIP?

A ZIP directory lets a reader jump straight to the manifest or a selected log without walking past a large video. Stored entries also make byte ranges easy to read. Tar works well for sequential streams but needs a scan or a separate index for random access. UFB already transfers large files independently over HTTP. Keep ZIP for offline use. The [Go SDK](go.html) exposes the same paths as a read-only filesystem.
