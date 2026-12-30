#!/bin/bash
set -euo pipefail
# Run from the repository root.
tmp=$(mktemp -d)
trap 'if [[ -n ${server:-} ]]; then kill "$server" || true; wait "$server" || true; fi; rm -rf "$tmp"' EXIT
export FEEDBACK_TEST_CLI="$tmp/ufb"
go build -o "$FEEDBACK_TEST_CLI" ./cmd/ufb-server
FEEDBACK_TEST_PORT=$(python3 -c 'import socket
with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    print(s.getsockname()[1])')
export FEEDBACK_TEST_PORT
[[ "$FEEDBACK_TEST_PORT" -ge 49152 ]]
"$FEEDBACK_TEST_CLI" serve --site "" --dir "$tmp/feedback" --port "$FEEDBACK_TEST_PORT" &
server=$!
for attempt in {1..50}; do
    curl -fs -o /dev/null "http://127.0.0.1:$FEEDBACK_TEST_PORT/.well-known/ufb.json" && break
    sleep 0.1
done
kill -0 "$server"
swift test --package-path apps/macos
