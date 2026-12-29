#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d "${TMPDIR:-/tmp}/v1-tests.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/pixel-potato-swift-modules" \
    Translation.swift OfflineTranslator.swift Tests/TranslationTests.swift -o "$temp/checks"
"$temp/checks"
