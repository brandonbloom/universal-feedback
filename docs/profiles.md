# Collector profiles

A collector supplies one or more artifacts. Each artifact identifies its format with a `profile` and a `mediaType`. The profile tells a reader what the bytes mean. The media type tells it how they are encoded.

For example, the web SDK can attach a page outline and a Go service can supply a goroutine dump. Store each under its own `artifacts/<uuid>` path. The files can share a bundle without either collector owning the root manifest.

A collector can serve [both kinds of composer](model.html#feedback-entry). For example, a browser extension can attach a screenshot to its standalone draft or share it with the page’s embedded composer after you confirm.

The [annotations profile](annotations.html) links comments to images, video frames, audio ranges and browser elements.

## How to extend the format

1. Use a registered profile or choose a publisher-controlled name with a major version, such as `example.org/react/tree/v1`. Keep that name stable across compatible changes.
2. Put collector-specific fields in the payload. The manifest stays shallow. Supply a schema or binary format, a synthetic fixture and privacy guidance.
3. Treat unknown profiles as opaque. Never resolve a profile name as a network address. Validate with a local schema before rendering structured contents. Verify the bytes independently against the manifest.

## Capability boundaries

A receiver may store a file without understanding its format. Acceptance, schema validation, privacy screening and display are separate operations. The [UFB Protocol](delivery.html) advertises receiver features at `GET /ufb`. The [privacy review](privacy.html) describes what was checked for a particular submission. Neither guarantees a profile-specific renderer.

The following [machine-readable catalog](spec/profiles.json) describes payloads for this draft. Schema paths are relative to the catalog. A profile entry does not imply that a collector ships on every platform.
