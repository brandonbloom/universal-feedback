# Android SDK

**0.1.2 alpha** · Android API 21+ · Kotlin and Java

The Android library in `android/` exposes `org.ufb`. It has no UI, automatic collectors, storage service or manifest permissions. An optional second library has a [feedback screen for TVs](#tv). An app can write, check and save a report entirely offline. The app asks for consent, shows the destination and decides when to retry. Write archives, check files and send on a worker thread.

<h2 id="install">Install</h2>

Each version is attached to a [GitHub release](https://github.com/brandonbloom/universal-feedback/releases). Add this repository in `settings.gradle.kts`, under `dependencyResolutionManagement`:

```kotlin
repositories {
    google()
    mavenCentral()
    ivy {
        url = uri("https://github.com/brandonbloom/universal-feedback/releases/download")
        patternLayout { artifact("android-v[revision]/[artifact]-[revision](-[classifier]).[ext]") }
        metadataSources { gradleMetadata() }
        content { includeGroup("org.ufb") }
    }
}
```

Then depend on an exact version. The [TV screen](#tv) brings the SDK with it.

```kotlin
dependencies {
    implementation("org.ufb:ufb:0.1.2")
    implementation("org.ufb:ufb-tv:0.1.2") // Only for a TV
}
```

A released version never changes. The package isn't on Maven Central yet. Any alpha version can change the API, so read the [changelog](changelog.html) before you move to a newer one.

<h2 id="android-embedding">Embedding</h2>

Open `android/` in Android Studio and run the [Little List app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list) on an emulator. Or build its debug APK from the repository root with JDK 17, Gradle 8.14.9 and Android SDK 35.

```sh
gradle -p android :little-list:assembleDebug
```

Check off a task, tap **Feedback** and write something. **+** adds `status.txt`, which lists the tasks and which are done. Tap its row to read it first. Tap **Save** and choose a local folder. Closing the form keeps the message for next time. The app needs no network permission. The copy is an unencrypted ZIP with the message, app details and any chosen status file.

## Write a report

A report follows the [sink spec](sink.html). It needs a message or a file, and nothing else.

```kotlin
import org.ufb.*

val paths = Report.attachmentPaths(listOf("Screenshot 12.png"))
val report = Report(
    "The board went blank.\n\n" + Report.place(paths[0]) + "\n\nReloading helps.",
    mapOf("subject" to "Blank board", "app" to "Corkboard", "version" to "2.4"),
    mapOf(paths[0] to pixels))
report.writeTo(outputStream)
```

`attachmentPaths` keeps each file's own name and changes only what some systems can't store. Show the paths to the person before sending. `place` is optional. Files that the message doesn't place come after it.

The fields take any name. A file that answers a named request goes in `data/`, such as `data/system.json`.

`writeTo` writes an unencrypted ZIP and closes the stream. Files are held in memory, so set a limit that suits the device, especially on older TVs. A report without files can also be saved as text, from `report.markdown`.

In Java:

```java
Report report = new Report("Can I reorder tasks?", Collections.singletonMap("app", "Little List"));
report.writeTo(destination);
```

<h2 id="shake">Shake to give feedback</h2>

A shake can open your feedback screen. It's off unless you add it, and needs no permission.

```kotlin
private val shake by lazy {
    ShakeToFeedback(this) { startActivity(Intent(this, FeedbackActivity::class.java)) }
}

override fun onResume() { super.onResume(); shake.start() }
override fun onPause() { shake.stop(); super.onPause() }
```

`start` returns false on a device without a motion sensor. A [TV](#tv) has its own way in. Pausing also keeps a second shake from opening feedback twice. Keep a visible way to open it, and let people turn the shake off.

<h2 id="tv">Android TV</h2>

The optional library in `android/tv/` exposes `org.ufb.tv`, a feedback screen that works with a remote. It pictures your app, then opens over the top of it with the keyboard up, so someone can speak into the keyboard's microphone or type. It needs no permission of its own and adds no dependencies to the SDK's.

```kotlin
private val feedback by lazy {
    TvFeedback(this) { report -> Client().send(report, Destination("https://example.org/feedback")) }.apply {
        fields = { mapOf("app" to "Corkboard", "version" to "2.4") }
    }
}

override fun onDestroy() { feedback.close(); super.onDestroy() }
```

Call `feedback.open()` from a button, and from a spare key on the remote if your app has one. `KEYCODE_MEDIA_RECORD` suits a remote with a record button.

- The picture is included from the start, and people can remove it. Set `includesScreenshot` to false if your app shows private things, and it's only suggested. Video is part of it, unless it's protected. Before Android 8 there is no picture. If your player closes before feedback opens, take the picture yourself and pass it to `open`.
- `fields` go along with the report, and **Details** on the screen lists them.
- Send from the keyboard's own Send key or from the screen. The draft survives closing the screen and a failed send, for as long as the activity does.
- Your app chooses where reports go, and sends them however it likes. Return a `Delivery`, and throw `IOException` if the report may not have arrived.
- Pause what's playing before `open`, because it can drown out or block the microphone. Resume it in `onClose`.

Run the [Little List TV app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list-tv) on an Android TV emulator with a receiver on your computer:

```sh
bin/ufb-server sink --tracker --dir "$(mktemp -d)" &
adb reverse tcp:8788 tcp:8788
gradle -p android :little-list-tv:installDebug
```

## Check for private details

`report.screen()` returns `findings`, the kinds of private details by path without the matched text, and `unchecked`, the files that only a person can check. It reads the message, fields, file names and text files up to 1 MiB. It misses things and removes nothing. In Java, call `ScreeningKt.screen(report)`.

<h2 id="comments">Comments on files</h2>

```kotlin
val comments = listOf(FileComment(paths[0], "This label is cut off.", x = 0.25, y = 0.6))
files[FileComment.PATH] = FileComment.encode(comments)
```

A point is a fraction of the picture as it is displayed, from the top left. For a recording, pass `startMs` and optionally `endMs`.

## Send a report

Declare `android.permission.INTERNET` in your app.

```kotlin
val client = Client()
val site = client.find("example.org")
// Show the message, the files, site.name, site.send?.url and site.visibility first.
val delivery = site.send?.let { client.send(report, it) }
```

`find` reads the site's own description of where feedback goes. It contacts only that origin, and drops the page address you give it. It refuses a public site that points into the person's own network. A site without an address for reports has an `email` instead. An embedded form that always sends to your own service can skip `find` and use `Destination(url)`.

If the report is larger than the site accepts and the site takes files later, the message goes first and the files follow. The optional last argument is called once the message itself is safe.

Keep the report until `send` returns with nothing in `missing`. Sending the same one again is safe and finishes an interrupted delivery. An answer other than success throws `RefusedReport` with its `status`. On another `IOException` the report may have arrived, so keep it and retry.

The default connection uses no cookies, passwords or cache, and follows no redirects. Pass `DirectConnection { sent, total -> … }` to show progress. To add your app's sign-in, implement `Connection` and refuse redirects in it too.

## Follow a report

A [tracker](tracker.html) answers with a `report` address. Keep it private, because it may work for anyone who has it.

- `client.read(address)` returns the `status`, whether the team `needsReply`, and the `messages`.
- `client.reply(address, Report("Yes, it works now."))` answers the team.
- `client.reports(site.reports)` lists the person's own reports, one page at a time.
- `client.remove(address)` removes a report. Ask first.

## Build and reference

From the repository root, use JDK 17, Gradle 8.14.9, Android SDK Platform 35 and Build Tools 34.0.0. Set ANDROID_HOME or supply android/local.properties. The standalone Gradle project uses Android Gradle Plugin 8.7.0, Kotlin 2.0.21 and Dokka 2.0.0.

```sh
gradle -p android assembleRelease testDebugUnitTest lintDebug dokkaGenerate
```

The local AAR is `android/build/outputs/aar/ufb-release.aar`. A host consuming the bare AAR must also include Kotlin stdlib 2.0.21, Gson 2.11.0 and OkHttp 4.12.0 with its transitive dependencies. The generated KDoc reference starts at `android/build/dokka/html/index.html`. No package is published.

To test against a real receiver, start a disposable `ufb-server sink --tracker` and set `UFB_TEST_SINK` to its address before running the tests. They run on the JVM and cover Kotlin and Java callers. Device behavior and background scheduling need separate testing.
