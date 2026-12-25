#!/usr/bin/env bash
# Attach the Android SDK to a GitHub release, once for each version. A released version never changes.
# Pass --check to build and try the package without releasing it.
set -euo pipefail
version=$(sed -n "s/^version = '\(.*\)'$/\1/p" android/build.gradle)
tag="android-v$version"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "android/build.gradle has no version" >&2; exit 1; }
if [[ "${1:-}" != --check ]]; then
  releases=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases" --jq '.[].tag_name')
  if grep -qxF "$tag" <<< "$releases"; then
    echo "$tag is already released. Raise the version in android/build.gradle to release again."
    exit
  fi
fi

rm -rf android/build/package
gradle -p android testReleaseUnitTest publishAllPublicationsToPackageRepository

# A release has no folders, so its files sit side by side.
out=$(mktemp -d)
mkdir "$out/$tag"
for name in ufb ufb-tv; do
  cp "android/build/package/org/ufb/$name/$version/$name-$version"{.aar,.module,-sources.jar} "$out/$tag/"
done

# Check the package itself, as an app would get it. The app's Kotlin is older than the SDK's.
app="$out/app"
mkdir -p "$app/src/main"
cat > "$app/settings.gradle" <<EOF
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        ivy {
            url = uri("$out")
            patternLayout { artifact("android-v[revision]/[artifact]-[revision](-[classifier]).[ext]") }
            metadataSources { gradleMetadata() }
            content { includeGroup("org.ufb") }
        }
    }
}
EOF
cat > "$app/build.gradle" <<EOF
plugins {
    id 'com.android.application' version '8.7.0'
    id 'org.jetbrains.kotlin.android' version '1.9.24'
}
android {
    namespace 'org.example.app'
    compileSdk 35
    kotlinOptions { jvmTarget = '1.8' }
    defaultConfig { minSdk 21 }
}
dependencies { implementation 'org.ufb:ufb-tv:$version' }
EOF
echo '<manifest><application /></manifest>' > "$app/src/main/AndroidManifest.xml"
mkdir "$app/src/main/kotlin"
cat > "$app/src/main/kotlin/App.kt" <<'EOF'
import android.app.Activity
import org.ufb.Client
import org.ufb.Destination
import org.ufb.tv.TvFeedback

class App : Activity() {
    val feedback = TvFeedback(this) { Client().send(it, Destination("https://example.org/feedback")) }
        .apply { fields = { mapOf("app" to "Example") } }
}
EOF
gradle -p "$app" assembleDebug
echo "The package works in an app."
if [[ "${1:-}" == --check ]]; then exit; fi

gh release create "$tag" "$out/$tag"/* --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --prerelease \
  --title "Android SDK $version" --notes "Add the repository from the [Android guide](https://ufb.brandonbloom.name/android.html#install), then depend on this exact version:

\`\`\`groovy
implementation 'org.ufb:ufb:$version'
implementation 'org.ufb:ufb-tv:$version' // The screen for Android TV
\`\`\`

This is an alpha. Any version can change the API. See the [changelog](https://ufb.brandonbloom.name/changelog.html)."
