# Universal Feedback Bundle

This unstable draft defines one complete offline representation. The [manifest schema](spec/manifest.schema.json) and the constraints below apply together. Try a [one-sentence example](note.json) or a [video declaration](video.json) with an illustrative digest.

## Minimal manifest

```json
{
  "ufb": "2026.12.20",
  "id": "eadfdbd3-230e-42b1-a535-d5097c98558c",
  "message": "Can I reorder tasks?"
}
```

A producer MUST assign a fresh UUID for new content. It MUST supply a nonblank message or at least one artifact. Titles, components, categories, contact details and reproduction steps are optional or omitted. Never infer identity from a UUID.

## Portable archive

Use a ZIP file with extension .ufb and stored entries, without encryption or compression. Encode the single root manifest.json as UTF-8 JSON. For each artifact include exactly one file at artifacts/ followed by its canonical lowercase UUID. No directory entries, additional files or duplicate names. Display names never determine filesystem paths. Consumers must treat content as untrusted bytes and must never execute embedded markup.

The archive is complete. A manifest alone can travel over HTTP first, but a partial archive fails validation. Use the CLI inspect operation to check hashes before delivery.

## Limits and integrity

- Manifest up to 128 KiB, with a message of at most 16,384 characters.
- Up to 16 artifacts with distinct UUIDs and nonzero sizes. Total evidence up to 128 MiB.
- Each artifact declares name, mediaType, size in bytes and lowercase SHA-256 hex over the exact bytes. Digests detect corruption and do not authenticate a reporter.
- Optional app, component and source labels are at most 128 characters. A traceId is a 32-character lowercase hex correlation hint. Never use one to grant access.
- Receivers reject undeclared fields under this draft. Independent implementations should compare decoded UUID values, ignore JSON member ordering and treat missing defaults like their schema values.

## Evidence conventions

| Profile | Payload |
|---|---|
| file | Default. Opaque selected bytes with a media type. |
| screenshot | A PNG captured with device permission. |
| page-outline | JSON array of tag and text pairs from explicitly marked elements. |
| breadcrumbs | JSON array of time and event pairs, oldest first. |

Preserve unknown profile names and handle the content as opaque. Logs and traces may be attached as files. An OpenTelemetry profile and multi-device recipe remain open for review.
