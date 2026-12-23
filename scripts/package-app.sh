#!/bin/bash
# Build a disk image for local installation on a Mac with the same architecture.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh
VERSION="$(plutil -extract CFBundleShortVersionString raw dist/Nabbo.app/Contents/Info.plist)"
NAME="Nabbo-$VERSION-$(uname -m).dmg"
STAGE="$(mktemp -d dist/package.XXXXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/content"
ditto dist/Nabbo.app "$STAGE/content/Nabbo.app"
ln -s /Applications "$STAGE/content/Applications"
hdiutil create -quiet -volname Nabbo -srcfolder "$STAGE/content" -format UDZO "$STAGE/$NAME"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --sign "$SIGN_IDENTITY" --timestamp=none "$STAGE/$NAME"
    codesign --verify --strict "$STAGE/$NAME"
fi
hdiutil verify -quiet "$STAGE/$NAME"
mv "$STAGE/$NAME" dist/
(cd dist && shasum -a 256 "$NAME" > "$NAME.sha256")
echo "Built dist/$NAME"
