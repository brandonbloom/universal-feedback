#!/usr/bin/env bash
set -euo pipefail
project=${1:?Pass a project name}
case "$project" in
  docs|extension|live)
    if [[ "$OSTYPE" == darwin* ]]; then
      command -v dot || brew install graphviz
    else
      command -v dot || { sudo apt-get update && sudo apt-get install -y graphviz; }
    fi ;;
esac
case "$project" in
  docs|extension|python|studio|web|live) python -m pip install -r requirements-dev.txt ;;
esac
case "$project" in
  extension|studio|web|live) python -m playwright install chromium ;;
esac
case "$project" in
  planner) python3 -m unittest ci.test_projects ;;
  docs)
    make site
    python -m openapi_spec_validator spec/openapi.json
    python -m unittest discover -s tests -p test_contract.py ;;
  python) python -m unittest discover -s tests -p 'test_p*.py' ;;
  go|cli|receiver)
    case "$project" in
      go) package=. ;;
      cli) package=./cmd/ufb ;;
      receiver) package=./receiver ;;
    esac
    go vet "$package"
    go test -race "$package" ;;
  swift) swift test --package-path swift ;;
  web)
    node --test web/tests/*.test.js
    python web/tests/composer.py ;;
  studio) python apps/web/browser_test.py ;;
  extension)
    make site
    python tests/extension.py ;;
  live)
    make build site
    python tests/live.py ;;
  android) gradle -p android testDebugUnitTest assembleRelease ;;
  macos|ios)
    command -v xcodegen || brew install xcodegen
    xcodegen generate --spec "apps/$project/project.yml"
    if [[ "$project" == macos ]]; then
      swift test --package-path apps/macos
      destination='platform=macOS'
    else
      destination='generic/platform=iOS Simulator'
    fi
    xcodebuild -project "apps/$project/Feedback.xcodeproj" -scheme Feedback -destination "$destination" CODE_SIGNING_ALLOWED=NO build ;;
  *) echo "Unknown project $project" >&2; exit 1 ;;
esac
