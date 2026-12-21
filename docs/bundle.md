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

## Proposed archive manifest

The Go CLI supports an experimental archive with a mostly flat `manifest.yaml`. Keep report fields at the top level and use one list of records for attachments. Try `bin/ufb pack -yaml -message "Can I reorder tasks?" note.ufb`. The minimal structure is shown below.

```yaml
ufb: "2026.12.20"
id: eadfdbd3-230e-42b1-a535-d5097c98558c
message: Can I reorder tasks?
```

Before switching, test that readers agree on strings such as `"yes"`, dates and leading zeros. Require unique keys and exclude tags, aliases and merge keys. The HTTP binding can continue to use JSON for the same data model.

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

## Why ZIP?

A ZIP directory lets a reader jump straight to the manifest or a selected log without walking past a large video. Stored entries also make byte ranges easy to read. Tar works well for sequential streams but needs a scan or a separate index for random access. UFB already transfers large files independently over HTTP. Keep ZIP for offline use. The [Go SDK](go.html) exposes the same paths as a read-only filesystem.

## Proposal for collector profiles

Reserve the archive root for protocol files and `artifacts/<uuid>` for payloads. Give each collector one or more artifact IDs. A collector keeps its own structure inside those files. This avoids plugin-specific root keys, path collisions and a different archive layout for every framework.

| Example profile | Payload | How to interpret it |
|---|---|---|
| page-outline | JSON array | [Page outline schema](spec/page-outline.schema.json) describing the Web SDK output |
| example.org/react/tree/v1 | JSON document | Proposed component hierarchy with local node IDs and parent references. Exclude props by default. |
| example.org/go/goroutines/v1 | UTF-8 text | Proposed goroutine dump. Preserve the original text for a version-aware viewer. |
| example.org/go/core/v1 | Binary file | Proposed native core dump. Require explicit review because process memory may contain secrets. |

Use a publisher-controlled name and major version for new profiles. A registry entry would associate that name with its media type, schema or binary format, privacy guidance and compatible readers. Use bundled or locally trusted schemas for validation. Opening a report must never fetch code or schemas from a payload-supplied URL.

### Capabilities and fallback

Distinguish storing bytes from validating, scrubbing and displaying a profile. A receiver could accept a Go dump for restricted storage without offering a viewer. Advertise those capabilities separately per profile. Preserve unknown optional profiles as opaque bytes under the same access restrictions. If a required processing step is unavailable, stop before sending and offer another destination or local export. Never silently omit an attachment.

Keep JSON Schema for the decoded manifest regardless of its archive encoding. Validate structured attachments separately against their profile schemas. Profile negotiation and required capabilities are proposals. The draft accepts a profile string and does not implement negotiation.
