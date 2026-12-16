#!/bin/bash
set -euo pipefail

# Use the same universal binary on both Intel and Apple Silicon hosts.
version=2.49.0
sha=ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53
tools="$(mktemp -d "$RUNNER_TEMP/FocusVault.XXXXXX")"
archive="$tools/xcodegen.zip"
curl -fsSL --retry 3 --max-time 90 -o "$archive" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
printf '%s  %s\n' "$sha" "$archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$tools"
"$tools/xcodegen/bin/xcodegen" generate
