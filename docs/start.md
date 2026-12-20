# Get started

Read the [vision](vision.html) for the intended experience and the [design review](review.html) for current limitations.

Someone noticing a small problem has already done useful work. Let them send one sentence or one screenshot. The receiving team can work out where it belongs.

UFB stands for both Universal Feedback and Universal Feedback Bundle. The specification covers the bundle format and the UFB Delivery Protocol. A reporter can save a bundle without connecting to anyone. A receiver can accept it without opening a ticket. If both sides support follow-up, the reporter can add a note later.

## Try it in two minutes

Open [Little List](demo.html), add a task and choose **Send feedback**. Attach a sample file or open **Review** and include the activity log. Save a bundle to inspect offline, or send it to the local receiver. Open **Sent** to append a note.

The demo is for a trusted local user. Anyone with access to this receiver can read and delete all submissions. Use synthetic data. The static site alone supports offline export.

## Run the source checkout

Use Python 3.12 and Graphviz with the dot executable on your path. From the repository root on macOS or Linux, run

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python build.py
python -m ufb serve
```

Visit [the local site](http://127.0.0.1:8787/). The server writes feedback.db in the working directory. Set UFB_DB to choose another SQLite file. Once dependencies are installed, the site and receiver work without internet access.

## From the command line

In a second activated shell, create and review a bundle before sending it. Add repeated --file options to pack attachments.

```sh
python -m ufb pack example.ufb --message 'Please add sorting'
python -m ufb inspect example.ufb
python -m ufb screen example.ufb
python -m ufb send example.ufb
python -m ufb history
```

Sending the same file again resumes a partial upload. Use `python -m ufb read ID` or `python -m ufb note ID 'More detail'`. To switch receivers, set UFB_URL to a trusted origin. Use HTTPS beyond loopback.

## From a web app

Serve the web directory at the same origin as the receiver. The entry module loads the composer only on demand.

```javascript
import { present } from './web/embed.js';

document.querySelector('#feedback').onclick = () =>
  present({ app: 'Little List', component: 'Tasks' });
```

A component is an optional suggestion. Clearing app context removes both fields. See the [integration guide](clients.html) for a custom UI, Swift and agent tools.
