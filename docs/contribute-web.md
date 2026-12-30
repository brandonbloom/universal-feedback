# Work on the web app and browser extension

Run commands from the repository root. Use synthetic data in a disposable browser profile. The demo receiver allows anyone with access to read or delete reports.

## Run the site

Use Go 1.26+, Python 3.12, Node 24 and Graphviz with `dot` on your path. On macOS or Linux, run

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m playwright install chromium
make serve
```

Open the [local site](http://127.0.0.1:8787/) or [Bundle Studio](http://127.0.0.1:8787/app/). The receiver keeps each report as a folder in `feedback`, in the working directory.

In a second shell, use [`ufb-server`](cli.html) to generate a sample for **Open a report**.

```sh
bin/ufb-server pack --message 'Please add sorting' example.ufb
bin/ufb-server inspect example.ufb
bin/ufb send --to 8787 example.ufb
```

## Release the web and Android SDKs

To release, raise `version` in `web/package.json` and add the change to the changelog. Run the full CI on the branch first. After the merge, [web-package.yml](https://github.com/brandonbloom/universal-feedback/blob/main/.github/workflows/web-package.yml) tests the package and attaches it to a GitHub release named `web-v` and the version. While the version is 0.x, raise the middle number if an app has to change its code, and the last number otherwise.

A released version is never replaced. Apps lock its checksum, so a changed file would break their installs. Update the address in the [install instructions](web.html#install) too.

The Android SDK works the same way. Raise `version` in `android/build.gradle`, and [android-package.yml](https://github.com/brandonbloom/universal-feedback/blob/main/.github/workflows/android-package.yml) makes a release named `android-v` and the version. Try the package first with `bash ci/android-package.sh --check`, which builds a small app from it. Update the version in its [install instructions](android.html#install).

## Search the documentation

Choose **Search** in the header or press Command-K or Ctrl-K. Use the arrow keys to browse matches, Enter to follow a link and Escape to close search. Queries stay in the browser.

`make site` runs the pinned Pagefind CLI from the Python environment. It indexes the article on each page listed in `site_sections.py`, including the registry. Navigation, the duplicate handbook, app screens and report data stay out of the index. The Pages build loads Pagefind from the project directory when you type. The local Go and Python servers restrict WebAssembly, so their development builds search a plain text copy of the same articles.

Run `python site/test_search.py` after `make site` to test local search. To check the published layout without deploying, run `UFB_STATIC_SITE=1 make site` followed by the same test. It intercepts browser requests and serves local files under `/universal-feedback/`. Rebuild with `make site` before resuming local development.

## Match the other web surfaces

The site, web composer, extension, Studio and tracker share these measurements. See [UI principles](ui.html) for what the other apps share too.

| Part | Use |
| --- | --- |
| Buttons and fields | 8px corners, 14px text at weight 500 |
| Menus and dialogs | 12px corners, shadow `0 8px 28px #0003` |
| Edges | One pixel, in a gray close to the surface |
| Hover and focus changes | 0.12 seconds, or none with reduced motion |
| Icons | `web/icons.js`. In `site/index.html`, write `<!-- icon:camera -->`. |

The site’s buttons use 15px text because its pages are for reading. Colors are in [Brand & theme](branding.html).

## Test Studio and the web composer

In an activated shell, run the relevant checks. Use `CHROMIUM` to select a local browser executable if needed.

```sh
python apps/web/browser_test.py
node --test web/tests/*.test.js
python web/tests/composer.py
```

Studio’s test starts a temporary local receiver. It covers capture denial, damaged files, read-only imports, subject edits, retrying after a lost answer, restoring drafts, recent reports and email. The composer test intercepts requests and uses synthetic attachments to verify local scrubbing and export. Use [Storybook](storybook.html) to inspect the screens and refresh snapshots.

Studio opens what `web/report.js` reads: `feedback.md` alone, or a ZIP with it. Check that text previews stop at 4 KiB and PNG, JPEG, WebP and GIF previews use local blob URLs. Other files show their name and size.

## Build and test Chromium

```sh
make extension
python tests/extension.py
```

Load `extension-build` as an unpacked extension in a disposable Chromium developer profile. Open a sample page and choose **Save feedback** from the extensions menu. No receiver is required for local export.

The offline test simulates capture and denial, saves reports and checks masked pixels. Add `--installed` to the Python command for a real toolbar capture in a temporary profile. This requires a full Chromium build with the DevTools `Extensions.triggerAction` command. Set `CHROMIUM` to a Chrome for Testing executable if needed.

The docs on port 8787 send to a local test receiver at `http://127.0.0.1:57704/feedback`. **Open local sender** and **Open local Studio history** target Studio on that port. The default development server on port 8787 does not serve those links.

## Add a kind of destination

Email, GitHub Issues and websites are plugins in `web/plugins.js`. Each one recognizes an address, and carries the button’s label, the question at **Send** and the delivery. The web composer, Studio and the extension all use them from there, so a new kind needs no change in those. Load the code that delivers on demand, as the others do.

This is the project’s own code. [Published plugins](destinations.html#integrations) are only matching rules.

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

1. Invoke the extension on a sample page. Enter a note and subject, save a copy and verify the download before closing.
2. In **To**, look up a website, then type an email address. Pick each again from the suggestions with the keyboard. Confirm that a lookup sends no draft data and that **Write email** opens the mail app.
3. Capture a synthetic page and mask a test value if Safari allows it. Deny capture and confirm a note alone still works.
4. Inspect the file and masked pixels in [Studio](web-app.html). Check the file with `bin/ufb-server inspect feedback.ufb`.
5. Inspect **Drafts and history**. Check that clearing history preserves the download.

Verify toolbar invocation, permission prompts, screenshot support and downloads on each platform. The shared Chromium tests cannot establish Safari behavior.
