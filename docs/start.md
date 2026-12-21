# Introduction

Universal Feedback Bus (UFB) gives apps a common way to collect and deliver feedback. A TV app, a website and a command-line tool can all send reports to the same receiver.

For example, a viewer says “it froze again” into the remote. The player can attach the playback position and a short log. The viewer can send the report without knowing which component failed.

- The [report builder](builder.html) lets the player send the message and selected files directly. The player can also use a [simple HTTP form](delivery.html#form).
- A [Universal Feedback Bundle](bundle.html) keeps the message and evidence together in a portable `.ufb` file. You can save and inspect it offline.
- A [destination](discovery.html) can accept feedback and stop there. If it offers a tracker, the viewer can return later to check for replies.

## Try it in two minutes

Open [Little List](demo.html), add a task and choose **Send feedback**. Attach a sample file or open **Review** and include the activity log. Save a bundle to inspect offline, or send it to the local receiver. Open **Sent** to append a note.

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

## From a web app

Serve the web directory at the same origin as the receiver. The entry module loads the composer only on demand.

```javascript
import { present } from './web/embed.js';

document.querySelector('#feedback').onclick = () =>
  present({ app: 'Little List', component: 'Tasks' });
```

A component is an optional suggestion. Clearing app context removes both fields. See the [integration guide](clients.html) for a custom UI, Swift and MCP tools.

See [design goals](vision.html) for proposed features and [design review](review.html) for implementation limits.
