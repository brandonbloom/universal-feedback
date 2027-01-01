#!/usr/bin/env bash
set -euo pipefail
project=${1:?Pass a project name}
suite=${2:-full}
if [[ "$project" == storybook ]]; then
  npm --prefix storybook ci --no-audit --no-fund
  npm --prefix storybook run build
fi
if [[ "$suite" == basic ]]; then
  # Avoid browser downloads, race instrumentation and native release builds on PRs.
  case "$project" in
    storybook) exit 0 ;;
    web) node --test web/tests/*.test.js; exit ;;
    studio)
      for file in apps/web/*.js; do node --check "$file"; done
      python -m py_compile apps/web/browser_test.py
      exit ;;
    extension)
      make extension
      for file in extension-build/*.js extension-build/web/*.js; do node --check "$file"; done
      python -m py_compile tests/extension.py
      exit ;;
    live) python -m py_compile tests/live.py; exit ;;
    android) gradle -p android testDebugUnitTest :little-list:assembleDebug :little-list-tv:assembleDebug; exit ;;
    macos|ios)
      if [[ "$project" == ios ]]; then
        bash -n ci/ios/testflight
        find swift/Sources/UFBTV swift/Sources/UFBUI swift/Tests/UFBUITests swift/Examples/LittleListTV swift/Examples/LittleListApp -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse
      else
        swiftc -frontend -parse ci/evidence/scrub.swift
        python3 -m unittest discover -s apps/macos/Tests
      fi
      find "apps/$project" apps/safari -name .build -prune -o -name '*.swift' -print0 |
        xargs -0 swiftc -frontend -parse
      plists=(apps/safari/Info.plist)
      if [[ "$project" == ios ]]; then plists+=(apps/ios/ShareExtension/Info.plist apps/ios/AppGroup.entitlements); fi
      python3 -c 'import plistlib, sys; [plistlib.load(open(p, "rb")) for p in sys.argv[1:]]' "${plists[@]}"
      exit ;;
  esac
elif [[ "$suite" != full ]]; then
  echo "Unknown suite $suite" >&2
  exit 1
fi
case "$project" in
  docs|live)
    if [[ "$OSTYPE" == darwin* ]]; then
      command -v dot || brew install graphviz
    else
      command -v dot || { sudo apt-get update && sudo apt-get install -y graphviz; }
    fi ;;
esac
case "$project" in
  swift|live)
    if [[ "$OSTYPE" == linux* ]]; then sudo apt-get update && sudo apt-get install -y libssl-dev zlib1g-dev; fi ;;
esac
case "$project" in
  dogfood|docs|extension|python|sink|storybook|studio|web|live) python -m pip install -r requirements-dev.txt ;;
esac
case "$project" in
  extension|storybook|studio|web|live) python -m playwright install chromium ;;
esac
case "$project" in
  dogfood) make build && python tests/dogfood.py ;;
  relay) npm --prefix relay ci --ignore-scripts --no-audit --no-fund && npm --prefix relay test ;;
  sink)
    python spec/check.py
    go vet ./sink
    go test -race ./sink
    bash ci/sink.sh ;;
  planner) python3 -m unittest ci.test_projects ;;
  docs)
    make site
    python -m openapi_spec_validator spec/openapi.json
    python -m unittest discover -s tests -p test_contract.py
    if [[ "$suite" == full ]]; then
      python -m playwright install chromium
      python site/test_search.py
      UFB_STATIC_SITE=1 make site
      python site/test_search.py
    fi ;;
  python)
    python -m unittest discover -s tests -p 'test_python_*.py'
    python -m examples.python ;;
  go|cli|receiver)
    case "$project" in
      go) package=. ;;
      cli) package=./cmd/ufb-server ;;
      receiver) package=./receiver ;;
    esac
    if [[ "$project" == go ]]; then go run ./examples/go; fi
    if [[ "$suite" == basic ]]; then
      go test -short $package
    else
      go vet $package
      go test -race $package
    fi ;;
  swift)
    swift test --package-path swift
    swift test --package-path cli
    # The manifest that other apps depend on.
    swift build
    swift build --package-path swift/Examples/LittleList ;;
  web)
    node --test web/tests/*.test.js
    python web/tests/composer.py
    python web/tests/sink.py
    python web/tests/visual_feedback.py ;;
  storybook) python storybook/test.py ;;
  studio) python apps/web/browser_test.py ;;
  extension)
    make extension
    python tests/extension.py ;;
  live)
    make build cli site
    python tests/live.py ;;
  android)
    gradle -p android testDebugUnitTest assembleRelease
    bash ci/android-package.sh --check ;;
  macos|ios)
    command -v xcodegen || brew install xcodegen
    xcodegen generate --spec "apps/$project/project.yml"
    if [[ "$project" == macos ]]; then
      UFB_TEST_CPU=1 bash ci/evidence/test.sh
      python3 -m unittest discover -s apps/macos/Tests
      swift test --package-path apps/macos
      destination='platform=macOS'
    else
      ci/ios/testflight archive
      destination='generic/platform=iOS Simulator'
    fi
    xcodebuild -project "apps/$project/Feedback.xcodeproj" -scheme Feedback -destination "$destination" CODE_SIGNING_ALLOWED=NO build ;;
  *) echo "Unknown project $project" >&2; exit 1 ;;
esac
