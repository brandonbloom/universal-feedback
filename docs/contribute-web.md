# Work on the web app and browser extensions

Run commands from the repository root. Use synthetic data in a disposable browser profile. The demo receiver allows anyone with access to read or delete reports.

## Run the site

Use Go 1.25.4+, Python 3.12, Node 24 and Graphviz with `dot` on your path. On macOS or Linux, run

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m playwright install chromium
make serve
```

Open the [local site](http://127.0.0.1:8787/) or [Bundle studio](http://127.0.0.1:8787/app/). The Go receiver writes `inbox.db` in the working directory. To exercise the Python prototype separately, stop the Go receiver and use `python -m ufb serve` with its own SQLite `feedback.db`.

In a second shell, use the Python CLI to generate a sample for **Open .ufb**. Studio reads the [older bundle](bundle.html), so the [Go CLI](cli.html) can't make one for it. Add `--file` for attachments.

```sh
python -m ufb pack --message 'Please add sorting' example.ufb
python -m ufb inspect example.ufb
python -m ufb screen example.ufb
python -m ufb send example.ufb
python -m ufb history
```

## Search the documentation

Choose **Search** in the header or press Command-K or Ctrl-K. Use the arrow keys to browse matches, Enter to follow a link and Escape to close search. Queries stay in the browser.

`make site` runs the pinned Pagefind CLI from the Python environment. It indexes the article on each page listed in `site_sections.py`, including the registry. Navigation, the duplicate handbook, app screens and report data stay out of the index. The Pages build loads Pagefind from the project directory when you type. The local Go and Python servers restrict WebAssembly, so their development builds search a plain text copy of the same articles.

Run `python site/test_search.py` after `make site` to test local search. To check the published layout without deploying, run `UFB_STATIC_SITE=1 make site` followed by the same test. It intercepts browser requests and serves local files under `/universal-feedback/`. Rebuild with `make site` before resuming local development.

## Test Studio and the web composer

In an activated shell, run the relevant checks. Use `CHROMIUM` to select a local browser executable if needed.

```sh
python apps/web/browser_test.py
node --test web/tests/*.test.js
python web/tests/composer.py
```

Studio’s test starts a temporary local receiver. It covers capture denial, bundle integrity, read-only imports, subject edits, resumable delivery after interruption, restoring receipts, recent report details and form submission. The composer test intercepts requests and uses synthetic attachments to verify local scrubbing and export. Use [Storybook](storybook.html) to inspect the screens and refresh snapshots.

Studio accepts contiguous stored ZIP32 entries in directory order. It validates `feedback.yaml`, member names, lengths and SHA-256 digests. Compressed entries, archive comments, ZIP64 and legacy JSON manifests are unsupported. Check that text previews stop at 4 KiB and PNG, JPEG, WebP and GIF previews use local blob URLs. Other files display metadata only.

## Build and test Chromium

```sh
make extension
python tests/extension.py
```

Load `extension-build` as an unpacked extension in a disposable Chromium developer profile. Open a sample page and choose **Save feedback** from the extensions menu. No receiver is required for local export.

The offline test simulates capture and denial, downloads bundles, verifies hashes and checks masked pixels. Add `--installed` to the Python command for a real toolbar capture in a temporary profile. This requires a full Chromium build with the DevTools `Extensions.triggerAction` command. Set `CHROMIUM` to a Chrome for Testing executable if needed.

The [hosted docs](extension.html) advertise a local test receiver at `http://127.0.0.1:57704/ufb`. **Open local sender** and **Open local Studio history** target Studio on that port. The default development server on port 8787 does not serve those links.

## Build the Safari host

The iOS and macOS Xcode projects embed the same Safari Web Extension. XcodeGen reads `apps/safari/extension.yml`. Safari and Chromium run the same files: everything in `extension` and every module at the top of `web`. A new file there reaches both without a list to update. Keep browser differences to feature checks in the shared code, and note them in the [compatibility table](extension.html#browsers).

For iOS, run

```sh
xcodegen generate --spec apps/ios/project.yml
open apps/ios/Feedback.xcodeproj
```

For macOS, run

```sh
xcodegen generate --spec apps/macos/project.yml
open apps/macos/Feedback.xcodeproj
```

Select the Feedback scheme. For a signed build configure the signing team for Feedback and FeedbackSafari. Run the app and enable the extension in Safari settings. The standalone macOS Swift package executable has no extension bundle.

## Verify Safari on each platform

1. Invoke the extension on a sample page. Enter a note and subject, save a bundle and verify the download before closing.
2. Choose **Change** beside **To**. Check the address against the [site description](discovery.html) and confirm lookup sends no draft data.
3. Capture a synthetic page and mask a test value if Safari allows it. Deny capture and confirm a note alone still works.
4. Inspect the file and masked pixels in [Studio](web-app.html). Check archive integrity with `python -m ufb inspect feedback.ufb`.
5. Turn on **Remember what I send**, save again and inspect **Open…**. Check that clearing history preserves the download.

Verify toolbar invocation, permission prompts, screenshot support and downloads on each platform. The shared Chromium tests cannot establish Safari behavior.
