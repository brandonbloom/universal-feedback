# Universal Feedback Bundle

This is the format at rest. A [report builder](builder.html) can [send fields and files directly](delivery.html) without ever writing a bundle. The [manifest schema](spec/manifest.schema.json) and the constraints below apply together. Try a [one-sentence example](note.json) or a [video declaration](video.json) with an illustrative digest.

## Minimal manifest

```yaml
ufb: "2026.12.20"
id: "eadfdbd3-230e-42b1-a535-d5097c98558c"
message: "Can I reorder tasks?"
```

A producer MUST assign a fresh UUID for new content. A single attachment is enough without a message. No title, category, contact details or reproduction steps are required.

<h2 id="titles">Titles</h2>

A title is an optional label for a report. A title alone cannot satisfy the requirement for a message or an attachment. For example, a client can add these top-level fields to the minimal manifest before assigning its ID.

```yaml
title: "Task reordering"
titleSource: "generated"
```

- `title` must contain 1–120 Unicode scalar values, including at least one non-whitespace character. Carriage returns and line feeds are forbidden.
- `titleSource` requires a title. Its only allowed value is `generated`, for an unedited AI suggestion. Omit the field for typed or edited titles. Clearing the title removes both fields.
- The same fields travel in [delivery](delivery.html) and offline exports. Screen titles alongside messages. Treat both as untrusted text.

## Portable archive

Use a stored ZIP with extension `.ufb`. The root contains one UTF-8 `feedback.yaml`. Each attachment has one entry named `artifacts/<uuid>` with its lowercase UUID. Use display names only as labels. Reject extra entries, duplicate paths, encrypted entries, compression and explicit directory entries.

Keep common metadata at the top level. The only collection is an optional list of flat attachment records. Each record points to the actual evidence by ID. Store structured diagnostics inside the files. For example, a report with just a three-byte log containing `abc` has this manifest.

```yaml
ufb: "2026.12.20"
id: "eadfdbd3-230e-42b1-a535-d5097c98558c"
artifacts:
  - id: "ad5c44ec-39ed-422d-811d-cdd884676870"
    name: "sample.log"
    mediaType: "text/plain"
    size: 3
    sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
```

For interoperability, writers use one field per line, keys as shown, two spaces before the list marker and four before subsequent fields. Use double-quoted strings with JSON escapes and positive decimal integers for byte counts. Omit absent values. An empty inventory may be written as `artifacts: []`. Disallow duplicate keys, tags, aliases, anchors and multiple documents. Apply [JSON Schema](spec/manifest.schema.json) to the decoded data. The [resumable HTTP method](delivery.html#resumable) uses the same declaration encoded as JSON.

An unpacked bundle has the same layout. Look for `feedback.yaml` at the directory root, then verify the declaration and exact set of regular files under `artifacts/`. Never infer consent to include extra files from their presence. The [Go CLI](cli.html) accepts either form.

The archive is complete. In a resumable transfer the declaration may arrive ahead of its attachments.

## Limits and integrity

- Manifest up to 128 KiB, with a message of at most 16,384 characters.
- Up to 16 artifacts with distinct UUIDs and nonzero sizes. Total evidence up to 128 MiB.
- Each artifact declares name, mediaType, size in bytes and lowercase SHA-256 hex over the exact bytes. Digests detect corruption and do not authenticate a reporter.
- Optional app, component and source labels are at most 128 characters. A traceId is a 32-character lowercase hex correlation hint. Never use one to grant access.
- Receivers reject undeclared fields under this draft. Independent implementations should compare decoded UUID values, ignore JSON member ordering and treat missing defaults like their schema values.

## Collector data

The root manifest and `artifacts/<uuid>` paths belong to the bundle format. Collectors store their data inside those artifacts. A [collector profile](profiles.html) can specify a JSON schema, a text convention or a binary format. Preserve unknown profiles as opaque bytes. For a concrete example, inspect the [catalog](spec/profiles.json).

[Annotations](annotations.html) are separate artifacts that attach comments to media or a browser selection.

## Archive capabilities

Every complete archive supports offline inspection, listing individual artifacts and checking integrity. Readers can open a single payload without extracting its neighbors. The [Go SDK](go.html) also supports a local view over multiple bundles. A layer adds evidence without changing earlier files. Layer order and links between submissions are outside the wire draft.

## Why ZIP?

A ZIP directory lets a reader jump straight to the manifest or a selected log without walking past a large video. Stored entries also make byte ranges easy to read. Tar works well for sequential streams but needs a scan or a separate index for random access. UFB already transfers large files independently over HTTP. Keep ZIP for offline use. The [Go SDK](go.html) exposes the same paths as a read-only filesystem.
