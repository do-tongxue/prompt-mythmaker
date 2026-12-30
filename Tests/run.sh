#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d "${TMPDIR:-/tmp}/v1-tests.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/pixel-potato-swift-modules" \
    Translation.swift OfflineTranslator.swift TranslationAgent.swift CodexTranslator.swift Tests/TranslationTests.swift -o "$temp/checks"
cp SpokenRules.json 方法索引.json 联网指导.txt 联网配置提示词.txt README.md Tests/SpokenCases.json "$temp/"
"$temp/checks"
