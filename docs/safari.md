# Safari extension

The [iOS](ios.html) and [macOS](macos.html) Xcode apps embed the same Safari Web Extension. It shares the [browser popup](extension.html), Web SDK and manifest with Chromium. A Safari report starts in the popup. It has no access to drafts or credentials saved by the native app.

<img class="screen" src="screens/popup-dark.png" alt="Shared Safari and Chromium feedback popup in dark mode">

## Build a containing app

Run one pair of commands from the repository root. XcodeGen reads the shared extension target from `apps/safari/extension.yml`. The Xcode build copies the popup and its SDK modules directly from source. The [Web SDK](web.html) provides capture, masking and export through `@fulbloom/ufb/extension`. The host supplies its tabs API and the canvas used for review.

```sh
xcodegen generate --spec apps/ios/project.yml
open apps/ios/Feedback.xcodeproj
```

```sh
xcodegen generate --spec apps/macos/project.yml
open apps/macos/Feedback.xcodeproj
```

Select the Feedback scheme. For a signed build, configure the signing team for Feedback and FeedbackSafari. Run the app, then enable the extension in Safari’s extension settings. The standalone Swift package executable on macOS has no extension bundle.

## Find a destination

Choose **Find destination** to check whether the active site advertises a feedback endpoint. This optional lookup fetches `/.well-known/ufb.json` from the page origin. The [UFB documentation](extension.html) uses its project-specific descriptor during local testing. It sends no note, screenshot, page path or query. Local export works without discovery.

## Check capture and export

1. Open a test webpage and invoke the extension. Type a short note and save a bundle. Check for a download before closing the popup.
2. Choose **Find destination** to look up the active site without sending the draft. Check the advertised methods against its [site description](discovery.html).
3. If visible-tab capture is available, capture a synthetic page and cover a test value in the preview. If Safari denies capture, continue with the note alone.
4. Open the downloaded file in the [web app](web-app.html) or use `bin/ufb verify feedback.ufb`. Check the file list and masked pixels.

The popup requests only active-tab access. Closing it discards the unsaved draft. The exported file is unencrypted. Toolbar invocation, permission prompts, screenshot support and download behavior need verification in Safari on each platform.
