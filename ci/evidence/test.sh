#!/bin/bash
# From the repository root on macOS. Only synthetic inputs are generated here.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O ci/evidence/scrub.swift -o "$work/scrub"
swiftc ci/evidence/fixture.swift -o "$work/fixture"

scrub() { env -i PATH=/usr/bin:/bin UFB_TEST_CPU="${UFB_TEST_CPU:-0}" "$work/scrub"; }
reject() {
    if scrub >"$work/result"; then
        echo "Unexpected success for $1" >&2
        exit 1
    fi
    test ! -s "$work/result"
}

for format in png jpeg; do
    echo "Checking $format masking"
    "$work/fixture" "$format" >"$work/input"
    scrub <"$work/input" >"$work/result"
    "$work/fixture" check <"$work/result"
done
for mode in blank key; do
    "$work/fixture" "$mode" | reject "$mode"
done
printf 'invalid' | reject malformed
dd if=/dev/zero of="$work/large" bs=1048576 count=17 2>/dev/null
reject oversized <"$work/large"
echo "Synthetic evidence checks passed"
