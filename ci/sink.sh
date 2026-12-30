#!/usr/bin/env bash
# Run the draft spec's Hurl suite against a disposable Go sink.
# The Hurl download needs libxml2.so.2. Where that is missing, set HURL.
set -euo pipefail
work=$(mktemp -d)
trap 'kill "${sink:-}" 2>/dev/null || true; rm -rf "$work"' EXIT
if [[ -z "${HURL:-}" ]] && ! HURL=$(command -v hurl); then
  name=hurl-8.1.0-x86_64-unknown-linux-gnu
  curl -fsSL -o "$work/hurl.tar.gz" "https://github.com/Orange-OpenSource/hurl/releases/download/8.1.0/$name.tar.gz"
  echo "b497e7ab328100c507f1f3323ebe7cc5990d831ae4f9473b74d40b02971da4ca  $work/hurl.tar.gz" | sha256sum -c -
  tar -xzf "$work/hurl.tar.gz" -C "$work"
  HURL="$work/$name/bin/hurl"
fi
export HURL
port=${PORT:-18788}
echo '[{"fields": [{"name": "browser", "label": "Browser", "when": {"platform": ["web"]}}]}]' > "$work/form.json"
go build -o "$work/ufb" ./cmd/ufb-server
"$work/ufb" sink --dir "$work/feedback" --form "$work/form.json" --port "$port" &
sink=$!
curl -fsS --retry 20 --retry-connrefused --retry-delay 1 -o /dev/null "http://127.0.0.1:$port/.well-known/ufb.json"
python3 spec/conformance.py "http://127.0.0.1:$port"
