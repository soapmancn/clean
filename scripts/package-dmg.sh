#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/build/Clean.app/Contents/Info.plist" 2>/dev/null || echo "1.1.0")"
ARCH="$(uname -m)"
APP_BUNDLE="$ROOT_DIR/build/Clean.app"
DMG_PATH="$ROOT_DIR/build/Clean-${VERSION}-${ARCH}.dmg"
STAGING_DIR="$ROOT_DIR/build/dmg_staging"

if [[ ! -d "$APP_BUNDLE" ]]; then
    "$ROOT_DIR/scripts/build-app.sh"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "==> Signing $APP_BUNDLE with $SIGN_IDENTITY..."
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

echo "==> Preparing DMG staging directory..."
rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/Clean.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating $DMG_PATH..."
hdiutil create -volname "Clean" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"
rm -rf "$STAGING_DIR"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "==> Signing DMG..."
    codesign --force --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "==> Submitting for Apple notarization..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
fi

echo "==> DMG complete: $DMG_PATH"
ls -lh "$DMG_PATH"
