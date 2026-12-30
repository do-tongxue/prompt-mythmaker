#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage="$(mktemp -d "$TMPDIR/pixel-potato.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cache="$TMPDIR/pixel-potato-swift-modules"
app="（土豆姐版）提示词翻译器.app"
out="$stage/$app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
cp Info.plist "$out/"
cp Avatar.png SpokenRules.json 方法索引.json 联网指导.txt 联网配置提示词.txt "$out/Resources/"
xcrun swiftc -parse-as-library -module-cache-path "$cache" -target arm64-apple-macosx13.0 -O \
    App.swift Visuals.swift Motion.swift ReferencePopover.swift Translation.swift OfflineTranslator.swift \
    TranslationAgent.swift CodexTranslator.swift Dictation.swift -o "$out/MacOS/PixelPotato"
xcrun swiftc -parse-as-library -module-cache-path "$cache" Artwork.swift -o "$stage/artwork"
"$stage/artwork" Avatar.png "$out/Resources/AppIcon.icns"
codesign --force --sign - "$stage/$app"
codesign --verify --deep --strict "$stage/$app"
if [[ -e "$app" ]]; then
    if [[ ! -f "$app/Contents/MacOS/PixelPotato" ]]; then echo "已有同名文件，未替换。"; exit 1; fi
    mv "$app" "$stage/previous.app"
fi
mv "$stage/$app" "$app"
echo "$PWD/$app"
