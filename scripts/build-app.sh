#!/bin/bash
# Builds dist/Nabbo.app: a release build for this Mac's processor.
#   scripts/build-app.sh
#   VERSION=1.0.0 SIGN_IDENTITY="Apple Development: …" scripts/build-app.sh
# Without SIGN_IDENTITY the app is ad-hoc signed, and macOS then treats every new
# build as a different app: it asks again for paste and keychain access.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.2.2}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Expected VERSION in major.minor.patch form" >&2
    exit 1
fi
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
mkdir -p dist
STAGE="$(mktemp -d dist/build.XXXXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Nabbo.app"

swift build -c release --product Nabbo
BIN="$(swift build -c release --show-bin-path)"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
swiftc -target "$(uname -m)-apple-macosx26.0" Sources/NabboUI/NabboIcon.swift scripts/render-icon.swift -o "$STAGE/render-icon"
"$STAGE/render-icon" "$STAGE/Nabbo.iconset"
iconutil -c icns "$STAGE/Nabbo.iconset" -o "$APP/Contents/Resources/Nabbo.icns"
cp "$BIN/Nabbo" "$APP/Contents/MacOS/"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp LICENSE "$APP/Contents/Resources/Nabbo-LICENSE.txt"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE.txt"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
if [[ -e dist/Nabbo.app ]]; then mv dist/Nabbo.app "$STAGE/previous.app"; fi
mv "$APP" dist/Nabbo.app
echo "Built dist/Nabbo.app ($VERSION)"
