# Browser extension

**Alpha · Chromium and [Safari](safari.html) · Local export and destination lookup**

Run `make extension` and load `extension-build` as an unpacked extension in a disposable Chromium developer profile. Open a sample page and choose **Save feedback** from the extensions menu. No receiver is required.

<img class="screen" src="screens/popup.png" alt="Extension popup with a local draft and destination lookup">

## Review and save

1. Write a note, choose **Capture visible tab**, or do both. Capture is optional. If it fails, the note stays available.
2. Check the visible area for names, messages and other private details. Drag across the preview to cover an area in solid black. Repeat as needed. Each completed drag overwrites pixels at the original resolution. To start over, choose **Remove screenshot** and capture again.
3. Check the contents beside **Save bundle**. Saving requests a local download named `feedback.ufb`. Closing the popup discards the draft. Inspect the downloaded bundle before sharing it.

<img class="screen" src="screens/capture.png" alt="Extension screenshot preview with masking controls">

## Find a destination

Choose **Find destination** to check the active site's [public description](discovery.html). The popup shows delivery addresses, accepted content, sign-in requirements and whether a tracker exists. This lookup contacts the site without the page path, query, cookies or draft. It never submits feedback. To deliver, open the saved file in the [web app](web-app.html) and review the destination there.

### Sending from the UFB docs

On the [hosted UFB documentation](https://www.brandonbloom.name/universal-feedback/), **Find destination** checks the project's published description. The local test receiver must run on the same device as the browser. A phone's loopback address points to that phone.

1. Choose **Save bundle** and confirm the download finished. If you edit or mask the draft again, save a new copy.
2. Choose **Open local sender**. This opens the local Studio at `http://127.0.0.1:57704/app/` in a new tab. Opening a tab closes the popup. Nothing from your draft is passed to that tab.
3. Choose **Open .ufb**, select your downloaded file, review the contents and choose **Send feedback**. The extension never submits directly or connects to the local collector during discovery.

## Privacy limits

The sole permission is `activeTab`. The extension adds no tab URL, title or history to the manifest. Those details can still appear in the pixels or your note. There is no automatic detection. The preview scales to fit the popup and masking requires a pointer. Omit the screenshot if you cannot review it confidently.

The extension encodes a fresh PNG from the reviewed canvas before hashing and packaging it. The bundle contains no separate original or mask layer. Masking does not erase browser memory, the source page or earlier downloads. The file is unencrypted. Choose a trusted download location.

## Verification

After building, run `python3 tests/extension.py` with Playwright and Chromium installed. The offline test simulates capture and denial, downloads bundles, verifies their hashes and checks the exported pixels.

Add `--installed` to also load the unpacked extension in a temporary profile and invoke its toolbar action on a synthetic page. This requires a full Chromium build with the DevTools `Extensions.triggerAction` command. Set `CHROMIUM` to a Chrome for Testing executable if needed. This check verifies real visible-tab capture. The download and masking checks run separately in the simulated popup.
