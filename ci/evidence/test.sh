#!/bin/bash
# From the repository root on macOS. Only synthetic inputs are generated here.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O ci/evidence/scrub.swift -o "$work/scrub"
swiftc ci/evidence/fixture.swift -o "$work/fixture"

scrub() { env -i PATH=/usr/bin:/bin "$work/scrub"; }
reject() {
    if scrub >"$work/result"; then
        echo "Unexpected success for $1" >&2
        exit 1
    fi
    test ! -s "$work/result"
}

for format in png jpeg; do
    "$work/fixture" "$format" | scrub | "$work/fixture" check
done
for mode in blank key; do
    "$work/fixture" "$mode" | reject "$mode"
done
printf 'invalid' | reject malformed
dd if=/dev/zero of="$work/large" bs=1048576 count=17 2>/dev/null
reject oversized <"$work/large"
echo "Synthetic evidence checks passed"
