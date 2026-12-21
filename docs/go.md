# Go SDK

The root package reads and writes bundles. The [CLI](cli.html) uses the same API. Run `go doc -all .` in the checkout for exported types and methods.

<h2 id="go-embedding">Embedding</h2>

Run the [Little List example](https://github.com/brandonbloom/universal-feedback/blob/main/examples/go/main.go) from the repository root.

```sh
go run ./examples/go
```

Little List creates a draft about reordering tasks and attaches a synthetic activity log. It records actions without task text. The example saves a bundle in a temporary directory, reopens it and prints the privacy checks and file path. Open the file in [Bundle Studio](web-app.html) to inspect it. Nothing is sent.

## Send an existing bundle

Open a reviewed file and keep it open until delivery finishes. Submit accepts the declaration. Resume streams the remaining bytes, even after a process restart.

```go
import (
    "context"

    ufb "github.com/brandonbloom/universal-feedback"
)

func send(ctx context.Context, path string, origin string) (ufb.Receipt, error) {
    bundle, err := ufb.OpenBundle(path)
    if err != nil {
        return ufb.Receipt{}, err
    }
    defer bundle.Close()
    client := ufb.Client{Origin: origin}
    receipt, err := client.Submit(ctx, bundle.Manifest())
    if err != nil {
        return ufb.Receipt{}, err
    }
    return receipt, client.Resume(ctx, bundle)
}
```

## Read files directly

`OpenBundle` checks the entire inventory and hashes every file before returning a read-only `fs.FS`. Keep the backing file unchanged. Use the artifact path derived from its ID. Its display name is untrusted.

```go
for _, artifact := range bundle.Manifest().Artifacts {
    data, err := fs.ReadFile(bundle, artifact.Path())
    if err != nil {
        return err
    }
    // Inspect data according to the artifact's profile.
    fmt.Println(artifact.Profile, len(data))
}
```

## Run the receiver

Use `bin/ufb serve` for the demo. The receiver package exposes an HTTP handler with a bbolt database. Close the handler after stopping HTTP service. Keep this single-user inbox on loopback. The Go and Python receivers use separate storage formats.

## Layered inspection

Call `ufb.Layers(base, addendum)` to obtain a read-only `fs.FS` over open bundles. Use `fs.WalkDir` to enumerate the combined inventory. Keep the original bundles open until the last read. See the [CLI example](cli.html) for naming and collision rules.

Each manifest appears under `layers/0001-<report-id>/feedback.yaml`, numbered in argument order. Artifact paths stay unchanged. Repeated report IDs and duplicate artifact paths fail construction. Closing any source makes subsequent opens on the view fail with `fs.ErrClosed`. A layer can expose private data even if another layer omits it. Only combine sources the reader may inspect.

## Draft and screen locally

The Go SDK reads legacy `title` and `titleSource` fields as `subject` and `subjectSource`. A manifest must use one spelling throughout. New bundles use the subject fields.

Start with `ufb.NewDraft(message)`. Set `draft.Manifest.Subject` for an optional [subject](bundle.html#subjects). Set `draft.Manifest.SubjectSource` to `"generated"` only for an unchanged AI suggestion. Clear the source with `""` when the reporter edits or removes the subject. Call `draft.Attach` for evidence the reporter chooses to include. A file alone is enough. Both `draft.Review()` and `bundle.Review()` return local checks without network access. To save locally, call `draft.WriteToZIP(w)` and close the destination yourself.

```go
checks, err := draft.Review()
if err != nil {
    return err
}
for _, check := range checks {
    fmt.Println(check.Location, check.Index, check.Status, check.Flags)
}
```

The manifest check covers the subject, message, context and attachment labels. Attachment indexes start at one in manifest order. The rules flag categories such as email and credentials without returning matches. An unchecked file needs manual inspection. A screened file can still contain secrets, especially in encoded text. Review reads one attachment at a time into memory.

Show the editable subject, message, destination, selected evidence and warnings in the draft. Call Submit when the reporter chooses **Send**. After acceptance, `client.Privacy(ctx, receipt.ID)` fetches the receiver's optional `privacy-review` results, including pending uploads and notes. Its rules may differ from the local checks.

## Suggest evidence before Send

After an explicit destination lookup, call `client.DiscoverSendChecks(ctx)`. This public GET uses the configured origin and ignores `client.HTTP` to omit delivery credentials. If you already have the [descriptor](discovery.html), use `ufb.ParseSendChecks(data)` instead. Both require `ufb.DestinationSchema` and at most 32 KiB. Keep the results with that origin and discard them when the destination changes. Discovery errors leave local checks available.

```go
checks := ufb.SendChecks{
    Local: []ufb.SendCheck{{
        ID: "screen", IfMissing: "image",
        WhenContains: "layout", Message: "Include a screenshot?",
    }},
    Discovered: discovered,
}
findings := checks.Evaluate(draft.Manifest)
```

Evaluation runs offline. Each source allows up to 16 rules. Larger lists are ignored. The first valid rule per ID wins within each source. Local findings come first. An omitted literal matches any message. Otherwise matching uses an ASCII case-insensitive substring. A rule can suggest a nonblank `message`, any `file`, or an `image` or `video` by media type.

Show each `finding.Check.Message` as plain text. Label findings with `finding.Discovered` using the destination origin. Offer Cancel to return to editing or Continue to proceed with ordinary validation and privacy safeguards. Submit never performs discovery or runs these advisories.

## Progress and retry

Replace the final Resume call in the send example to display receiver-confirmed bytes across all artifacts.

```go
err = client.ResumeWithProgress(ctx, bundle, func(p ufb.Progress) {
    fmt.Printf("%d / %d bytes confirmed\n", p.Confirmed, p.Total)
})
return receipt, err
```

The callback runs synchronously after checking the remote manifest and all offsets, then after each valid chunk acknowledgment. Message-only reports need just Submit and produce no progress callbacks. Cancel through the context. Keep the bundle open and unchanged throughout delivery.

If the receipt was lost, repeat Submit with the identical manifest. After an interrupted upload or a PUT conflict, call Resume again to read fresh offsets. Use `errors.Is(err, ufb.StatusError(409))` to recognize conflicts. A conflict during Submit means the ID already names different content. Stop and inspect the source on a manifest mismatch or HTTP 422. The SDK does not schedule retries.

## Reading an unpacked bundle

`ufb.ParseMarkdown(data)` reads a [Markdown bundle](bundle.html#markdown) into a validated manifest. It preserves the message and performs no file or network access. To pack a text report, use `draft := ufb.Draft{Manifest: manifest}` and call `draft.WriteToZIP(w)`. Supply any declared files in `draft.Parts` keyed by artifact UUID.

`OpenBundle` accepts a ZIP file or a directory containing `feedback.yaml`. It snapshots directory contents in memory before verification. The writer quotes strings, including dates, leading zeros and merge-like text. The reader expects one UTF-8 document with unique string keys and positive decimal sizes. It rejects anchors, aliases, merge keys and custom tags. Use explicit `null` only for nullable fields. HTTP delivery uses JSON in either case.
