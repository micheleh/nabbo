#!/bin/bash
# Builds dist/Nabbo.app: a release build for this Mac's processor.
#   scripts/build-app.sh
#   VERSION=1.0.0 SIGN_IDENTITY="Apple Development: …" scripts/build-app.sh
# Without SIGN_IDENTITY the app is ad-hoc signed, and macOS then treats every new
# build as a different app: it asks again for Accessibility and keychain access.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.1.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="dist/Nabbo.app"

swift build -c release --product Nabbo
BIN="$(swift build -c release --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Nabbo" "$APP/Contents/MacOS/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($VERSION)"
