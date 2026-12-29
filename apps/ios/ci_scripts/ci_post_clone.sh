#!/bin/bash
# Xcode Cloud checks out the sources without the generated iOS project.
# The apps/ios start rule covers this script. See docs/contribute-apple.md
# for how to verify the trigger before debugging a missing build here.
set -euo pipefail
: "${CI_PRIMARY_REPOSITORY_PATH:?}"
cd "$CI_PRIMARY_REPOSITORY_PATH/apps/ios"

tools="$(mktemp -d)"
trap 'rm -rf "$tools"' EXIT
version=2.49.1
sha256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
(
  cd "$tools"
  curl --fail --silent --show-error --location --retry 3 --max-time 120 \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" -o xcodegen.zip
  echo "$sha256  xcodegen.zip" | shasum -a 256 -c -
  unzip -q xcodegen.zip
)
"$tools/xcodegen/bin/xcodegen" generate --spec project.yml
