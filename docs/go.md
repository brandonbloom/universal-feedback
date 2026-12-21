# Go SDK

The root package reads and writes bundles. The [CLI](cli.html) uses the same API. Run `go doc -all .` in the checkout for exported types and methods.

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
