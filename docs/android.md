# Android SDK

**0.1.0 alpha** · UFB draft 2026.12.20 · Android API 21+ · Kotlin and Java

The Android library in `android/` exposes `org.ufb`. It has no UI, automatic collectors, storage service or manifest permissions. A host can prepare, review and export a report entirely offline. Run hashing, file operations, screening and blocking network calls on a worker thread. The app owns the consent flow, destination, lifetime and retry schedule.

<h2 id="android-embedding">Embedding</h2>

Open `android/` in Android Studio and run the [Little List app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list) on an emulator. Or build its debug APK from the repository root with JDK 17, Gradle 8.14.9 and Android SDK 35.

```sh
gradle -p android :little-list:assembleDebug
```

Mark the sample task complete and edit the suggested note. Choose **Include task status** to attach `status.txt` with the completion flag. Tap **Save bundle** and choose a local folder. The app needs no network permission. The unencrypted bundle includes the note, app details and any selected status file.

## Kotlin

Start with a sentence or call `Draft()` and attach a file. An app can offer additional diagnostics independently. Collect them only after opt-in.

```kotlin
import org.ufb.*

fun prepare(includeLog: Boolean): Report {
    val draft = Draft("Can I reorder tasks?")
    draft.subject = "Task reordering"
    if (includeLog) {
        draft.attach("sample.txt", "text/plain", "Sample event".toByteArray())
    }
    return draft.review()
}
```

Show the editable [subject](bundle.html#subjects), message, optional app, component and traceId, and the list of artifacts in one draft. For an unchanged AI suggestion set `draft.subjectSource = "generated"` after setting the subject. Changing the subject clears its source. Set the subject to null to remove it. Use `report.open(artifact.id)` for a preview and `report.manifest` for the full declaration. Treat labels and payloads as untrusted. Never render active content. To revise, change the draft, remove unwanted attachments with `draft.remove(id)` and call `draft.review()` again. This local call creates a snapshot with a fresh ID. Keep the same Report for every retry.

`report.privacy()` screens metadata including the subject and UTF-8 text or JSON attachments up to 1 MiB each for possible credentials and email addresses. Binary, oversized, invalid UTF-8 and NUL-containing files are unchecked. Findings contain categories and positions. Screening can miss sensitive information. Nothing is redacted.

For a user-selected export, call `report.writeTo(outputStream)`. This closes the stream. Reopen a stored ZIP with `feedback.yaml` using `Report.read(file)`. The SDK checks the inventory, CRCs and SHA-256 before returning a report. Keep sensitive copies in app-private storage and handle retention explicitly. Evidence is copied into memory. Apply a device-appropriate budget well below the protocol's 128 MiB ceiling, especially on older TVs.

## Java

```java
import org.ufb.*;
import java.io.IOException;
import java.io.OutputStream;

class Feedback {
    static Report export(OutputStream destination) throws IOException {
        Draft draft = new Draft("Can I reorder tasks?");
        draft.setSubject("Task reordering");
        Report report = draft.review();
        report.writeTo(destination);
        return report;
    }

    static Receipt send(Client client, Report reviewed) throws IOException {
        Receipt receipt = client.submit(reviewed);
        client.resume(reviewed);
        return receipt;
    }
}
```

## Optional Send checks

On explicit lookup only, call blocking `SendChecks.discover(origin)` on a worker thread with the chosen HTTPS origin (HTTP for loopback). The anonymous GET to `/.well-known/ufb.json` reveals a visit. It follows no redirects. Alternatively pass descriptor bytes to `SendChecks.parseDescriptor(bytes)`. Both require the exact `SendChecks.SCHEMA` and at most 32 KiB. They read only the rules. Verify delivery separately. On IOException keep the draft and use local checks. Discard discovered rules when the destination changes.

```kotlin
fun checkBeforeSend(draft: Draft, discovered: List<SendCheck>): List<SendFinding> {
    val local = listOf(SendCheck("screen", "image", "Include a screenshot?", "screenshot"))
    return draft.sendFindings(local, discovered)
}
```

Run this offline after edits and before sending. The optional literal matches a message substring ignoring ASCII case. Omit it for an unconditional check. A blank message is missing. Any attachment counts as `file`. The declared MIME prefix determines `image` or `video`. Each list accepts up to 16 rules and ignores malformed entries and later duplicate IDs. An oversized list is ignored in full. Local findings come first and survive matching destination IDs.

Show `finding.rule.message` as plain text with no links or markup. For `SendCheckSource.DESTINATION`, label it with the chosen origin. Offer **Cancel** to return to editing and **Continue** to proceed with normal validation, privacy review and consent. The SDK has no UI and never invokes checks automatically.

## Optional delivery

For built-in HTTP, declare `android.permission.INTERNET` in the host app and use `Client("https://feedback.example.org")` with your own trusted origin. Only loopback allows HTTP, subject to Android network policy. Loopback means the device itself. Redirects are disabled. Supply `Client(transport)` for a custom `Transport`, including authentication. The transport receives the reviewed data and must enforce the destination and protect the response.

- Use `client.capabilities()` for optional discovery. Check draft equality, features and size limits before relying on them. A text-only POST needs no discovery or history.
- After the user chooses to send, call `client.submit(report)`. Persist the validated receipt immediately if needed. It acknowledges the declaration alone.
- For evidence, call `client.resume(report, minOf(caps.chunkBytes, 1048576))` with discovered limits or use the default 1 MiB chunk. Resume checks the remote declaration and offsets and verifies each acknowledgment. After interruption or HTTP 409, retry resume with the original report. Recover a lost receipt by repeating submit. Handle `HttpError.status` and other IOExceptions in the app.
- Where supported, use `client.read(report.id)`, `client.history()` and `client.privacy(report.id)` for progress, recent reports and receiver screening. History can expose other people's reports in a shared inbox.
- Call `client.append(report.id, note)` with a reviewed `Note("Another detail")`. Retain the same note, including its UUID, for retries.

## Build and reference

From the repository root, use JDK 17, Gradle 8.14.9, Android SDK Platform 35 and Build Tools 34.0.0. Set ANDROID_HOME or supply android/local.properties. The standalone Gradle project uses Android Gradle Plugin 8.7.0, Kotlin 2.0.21 and Dokka 2.0.0.

```sh
gradle -p android assembleRelease testDebugUnitTest lintDebug dokkaGenerate
```

The local AAR is `android/build/outputs/aar/ufb-release.aar`. A host consuming the bare AAR must also include Kotlin stdlib 2.0.21, Gson 2.11.0 and OkHttp 4.12.0 with its transitive dependencies. The generated KDoc reference starts at `android/build/dokka/html/index.html`. No package is published.

For the optional Go interoperability test, run these commands from the repository root. The test creates a temporary inbox and launches its own receiver on an ephemeral loopback port.

```sh
go build -o android/build/ufb ./cmd/ufb
gradle -p android testDebugUnitTest -PufbCli=build/ufb
```

The JVM tests cover Kotlin and Java callers. Device behavior, background scheduling and Android TV interaction require separate host testing.
