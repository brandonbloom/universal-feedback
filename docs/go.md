# Go SDK

The root package writes, reads and sends reports as the [sink spec](sink.html) and [tracker spec](tracker.html) describe. The [CLI](cli.html) uses the same API. Run `go doc -all .` in the checkout for exported types and methods.

<h2 id="go-embedding">Embedding</h2>

Run the [Little List example](https://github.com/brandonbloom/universal-feedback/blob/main/examples/go/main.go) from the repository root.

```sh
go run ./examples/go
```

Little List writes a report about reordering tasks and attaches a synthetic activity log. It records actions without task text. The example prints the privacy flags and saves a bundle in a temporary directory. Nothing is sent. A bundle is an ordinary ZIP file, so any unzip tool opens it.

## Write a report

```go
draft := ufb.NewDraft("Captions stop after the ad.")
draft.Fields["subject"] = "Captions freeze"
draft.Fields["app"] = "Player"
path := draft.Attach("Screenshot 12.png", pixels)
draft.Message += "\n\n" + ufb.Place(path, "The frozen caption") + "\n\nReloading helps."
```

`Attach` keeps the file's own name and changes only what some systems can't store. It returns the path in the bundle, so show that name to the reporter. `Place` puts the file between two paragraphs. Files that the message doesn't place follow it.

`Fields` takes any name. Use the [fields in the spec](sink.html) where they fit. `AddData` adds a file that answers a named request, such as `system.json`.

Call `draft.WriteTo(w)` to save a bundle, or `draft.Report()` to check it, screen it and send it. Each draft has an ID, so sending it again is safe.

## Send a report

```go
var client ufb.Client
site, err := client.Discover(ctx, "https://example.org/some/page")
if err != nil {
    return err
}
// Show site.Name, site.Send.URL and site.Audience before sending.
sent, err := client.Send(ctx, site, report)
```

`Discover` reads the site's own description of where feedback goes. It sends no cookies or credentials, follows no redirects, and refuses a public site that points into the reporter's own network. When `site.Send.URL` is empty, `site.Email` holds a mailbox instead.

`Send` posts the Markdown alone when there are no files. If the bundle is larger than the site accepts and the site takes files later, the message goes first and the files follow. `sent.Missing` lists files that still have to arrive. If the message arrived but a file failed, both `sent` and the error are set. Send the same report again to finish it.

Set `client.HTTP` to add sign-in. Discovery never uses it.

## Follow a report

A [tracker](tracker.html) also answers with addresses. `sent.Page` is for people. `sent.Report` works with the client.

```go
report, err := client.Read(ctx, sent.Report)
err = client.Reply(ctx, sent.Report, answer) // The answer is a report too.
err = client.Remove(ctx, sent.Report)
```

`client.Reports(ctx, site.Tracker.Reports)` lists the reporter's own reports.

## Read a report

```go
report, err := ufb.Open("feedback.ufb", ufb.MaxUnpacked)
if err != nil {
    return err
}
defer report.Close()
fmt.Println(report.Field("subject"), report.Message)
for _, path := range report.Paths() {
    file, err := report.Open(path)
    // ...
}
```

`Open` takes a .ufb file, a `feedback.md` or an unpacked folder. It checks everything before it returns and bounds the unpacked size. Use `ParseBundle` or `ParseMarkdown` for data from elsewhere. Unknown fields stay in `Fields`. Treat all of it as untrusted.

## Look for private data

`report.Screen()` runs on this device. It names the kinds of private data it finds in each file, such as `email` or `credential`, and lists the files that only a person can check. It misses plenty, so an empty answer proves nothing.

## Receive reports

The `sink` package is an HTTP handler that stores each report as a folder. Set `Tracker` to let people on the same computer follow what they sent. See [the receiver guide](receiver.html).

The `legacy` package reads the older bundle format for this project's own queue. New code shouldn't use it.
