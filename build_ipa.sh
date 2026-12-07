#!/usr/bin/env bash
# Build an unsigned MusicTape .ipa on macOS.
# Usage: ./build_ipa.sh   (or: bash build_ipa.sh)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

# Toolchain: xcodegen generates the project, xcodebuild compiles it.
for tool in xcodegen xcodebuild; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "error: $tool not found (brew install xcodegen, and install Xcode)" >&2
    exit 1
  fi
done

# The icon is committed; regenerate it only when it is missing.
if [ ! -f App/Assets.xcassets/AppIcon.appiconset/AppIcon.png ]; then
  python3 scripts/make_icon.py
fi

xcodegen generate --spec project.yml

xcodebuild build \
  -project MusicTape.xcodeproj \
  -scheme MusicTape \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP=build/DerivedData/Build/Products/Release-iphoneos/MusicTape.app
IPA=../dist/MusicTape-unsigned.ipa

python3 scripts/pack_ipa.py pack "$APP" "$IPA"
python3 scripts/pack_ipa.py verify "$IPA" --expect-bundle-id dev.zakif.musictape

echo "ipa:  $(cd "$(dirname "$IPA")" && pwd)/$(basename "$IPA")"
echo "size: $(du -h "$IPA" | cut -f1)"
