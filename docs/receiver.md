# Go receiver

`ufb-server sink` receives reports on your own computer. It follows the [sink spec](sink.html) and keeps each report as a folder you can open without any software.

```sh
bin/ufb-server sink --tracker --dir "$(mktemp -d)" --name "Little List" --visibility private
```

It listens on `http://127.0.0.1:8788`. Send it something with [`ufb`](cli.html), or with nothing but curl.

```sh
curl -H 'Content-Type: text/markdown' -d 'Captions stop after the ad.' http://127.0.0.1:8788/feedback
```

| Flag | Effect |
| --- | --- |
| `--tracker` | Lets people on this computer follow, answer and remove reports, as in the [tracker spec](tracker.html). Open [the list](http://127.0.0.1:8788/) in a browser. |
| `--form FILE` | Asks for the details in a [form](sink.html), such as `spec/examples` shows. |
| `--name`, `--visibility` | Tell reporters who receives their report and who can read it. |
| `--max-bytes N` | Limits one request, 32 MiB by default. Files over the limit follow the message. |
| `--any-origin` | Lets web pages on every site send reports. They still can't read any. |

A report's folder holds `report/` as it was sent, `receipt.json` and `replies/`. The receipt holds upload addresses, so keep the folder private and out of any website. Removing a report deletes its contents and replies. The ID stays, so sending it again gets 410.

There are no accounts. With `--tracker`, everyone on this computer counts as the reporter of everything. The list and the reports refuse other computers and scripts from other sites. Don't put this receiver behind a proxy. For a site with accounts, use the `sink` package as an example and check who is asking.

<h2 id="serve">Receiver with the site and Studio</h2>

`ufb-server serve` is `ufb-server sink --tracker` with this site, Studio and the demo in front of it. It keeps each report as a folder in `--dir`. It is for one trusted user on loopback.

### Run a disposable inbox

With the Go toolchain installed, run this from the repository root. Choose an unused local port and keep the printed directory private.

```sh
inbox=$(mktemp -d)
echo "$inbox"
go run ./cmd/ufb-server serve --site '' --dir "$inbox/feedback" --port 18787
```

Use synthetic data. Read the site description at `http://127.0.0.1:18787/.well-known/ufb.json`. Restart with the same folder to resume.

The server checks the connecting peer, Host, Origin and browser fetch metadata. Serve any trusted browser UI from the same origin. Keep reports and backups outside the static site. Do not proxy this service or bind it to a shared network. Local processes can read, change and delete every report. There are no accounts or per-reporter views.

### Opt in to docs dogfooding

For a private test, use the disposable directory above and start a separate receiver on the required address, `127.0.0.1:57704`.

```sh
go run ./cmd/ufb-server serve --site '' --dir "$inbox/docs" --port 57704 --docs-feedback
```

This trusts **every page and script** on each of these origins to submit reports and files, including unrelated pages and any process serving the local preview port.

- `https://ufb.brandonbloom.name`
- `http://127.0.0.1:8787`
- `http://localhost:8787`

The docs form and the browser extension POST a report to `http://127.0.0.1:57704/feedback`, exactly as the [sink spec](sink.html) says. The browser may request local network permission. This lets the listed origins send. It doesn't let them read any reports.

Stop the receiver or restart without `--docs-feedback` to disable access. Leave it off for releases.

### Single-user browser development

Only on a private development machine, opt into treating local browser messages as the operator's own feedback. Use a private, existing `approved` directory in the same queue that the MCP operator reads. Leave this option off on shared machines.

```sh
ufb-server serve --port 57704 --docs-feedback --dir "$queue/feedback" \
  --local-sender-dir "$queue/approved"
```

The receiver checks the socket, Host, exact Origin and browser fetch metadata. It records a private digest of the report only when it first arrives. Local docs at `http://localhost:8787` and `http://127.0.0.1:8787` and Studio at `http://127.0.0.1:57704` can send. Hosted docs, missing browser headers and retries of earlier reports cannot acquire this status. To stop trusting new reports, omit the flag and restart.

A local process can imitate a browser. Scripts on either local origin also share that trust. Use only trusted development pages. The assumption covers the screened message after uploads finish. Attachments and replies remain untrusted. See the [Web SDK](web.html#sender) for signed-in sites.
