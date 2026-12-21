# Introduction

Universal Feedback Bus (UFB) gives you and your agents one way to report a problem or suggest a change across apps and websites. You choose what to share, where to send it and whether to save it for later.

Say a video freezes every time you turn on captions. Even if the site has no feedback button, you can use the [browser extension](extension.html) to capture the player, cover your account name and add a sentence about what happened. Save the [bundle](bundle.html) and open it in the [web app](web-app.html) to review it and [find a destination](discovery.html).

You can also ask your agent to draft a note from your conversation. With the [MCP server](mcp.html), it can show you the wording and destination before you approve sending. If the destination offers a tracker, you can check back for replies.

## Try it in two minutes

Open [Little List](demo.html), add a task and choose **Create feedback** on the hosted site or **Send feedback** on the local demo. Attach a sample file or open **Review** and include the activity log. Save a bundle to inspect offline. If you run the local receiver, you can also send it and open **Sent** to append a note.

The demo is for a trusted local user. Anyone with access to this receiver can read and delete all submissions. Use synthetic data. The static site alone supports offline export.

## Run the source checkout

Use Go 1.25.4+, Python 3.12 and Graphviz with the dot executable on your path. From the repository root on macOS or Linux, run

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
make serve
```

Visit [the local site](http://127.0.0.1:8787/). The Go receiver writes inbox.db in the working directory. Use the Python prototype separately with `python -m ufb serve` and its own SQLite feedback.db. Once dependencies are installed, the site and receiver work without internet access.

## From the command line

In a second activated shell, create and review a bundle before sending it. Append file paths to the [pack command](cli.html) to include attachments.

```sh
bin/ufb pack -message 'Please add sorting' example.ufb
bin/ufb inspect example.ufb
bin/ufb screen example.ufb
bin/ufb send example.ufb
bin/ufb history
```

Sending the same file again resumes a partial upload. Use `bin/ufb read ID` or `bin/ufb note ID 'More detail'`. To switch receivers, set UFB_URL to a trusted origin. Use HTTPS beyond loopback.

## What an app integration adds

A video player can offer to include the playback position, caption language and a short log. You decide which details to keep. Developers can use the [report builder](builder.html) for a custom interface or add a ready-made feedback dialog to a web app.

Serve the web directory at the same origin as the receiver. The entry module loads the composer only on demand.

```javascript
import { present } from './web/embed.js';

document.querySelector('#feedback').onclick = () =>
  present({ app: 'Little List', component: 'Tasks' });
```

A component is an optional suggestion. Clearing app context removes both fields. See the [integration guide](clients.html) for a custom UI, Swift and MCP tools.

See [design goals](vision.html) for proposed features and [design review](review.html) for implementation limits.
