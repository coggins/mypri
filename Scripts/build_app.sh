#!/bin/bash
# Builds MyPri.app: compiles the Swift package in release mode and
# assembles a standard macOS .app bundle with icon + Info.plist.
#
#   Scripts/build_app.sh              build and sign
#   Scripts/build_app.sh --notarize   also have Apple notarize it
#
# Signs with the "Developer ID Application" certificate in the keychain, or
# ad-hoc if there isn't one. MYPRI_SIGN_IDENTITY overrides the choice.
# Notarizing uses the notarytool login saved in the keychain as "MyPri"
# (see the README); MYPRI_NOTARY_PROFILE overrides the name.
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARIZE=false
case "${1:-}" in
    "") ;;
    --notarize) NOTARIZE=true ;;
    *) echo "Usage: $0 [--notarize]" >&2; exit 2 ;;
esac

IDENTITY="${MYPRI_SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}"
NOTARY_PROFILE="${MYPRI_NOTARY_PROFILE:-MyPri}"

if $NOTARIZE && [[ "$IDENTITY" != "Developer ID Application: "* ]]; then
    echo "Notarizing needs a \"Developer ID Application\" certificate in the keychain." >&2
    exit 1
fi

APP_NAME="MyPri"
BUILD_DIR=".build/release"
APP_BUNDLE="dist/${APP_NAME}.app"

echo "==> Building Swift package (release)…"
swift build -c release

echo "==> Assembling app bundle…"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

if [[ -n "$IDENTITY" ]]; then
    echo "==> Code signing (${IDENTITY})…"
    # Notarization requires the hardened runtime and a secure timestamp.
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP_BUNDLE"
else
    echo "==> Code signing (ad-hoc)…"
    codesign --force --sign - "$APP_BUNDLE"
fi
codesign --verify --strict "$APP_BUNDLE"

if $NOTARIZE; then
    ZIP="dist/${APP_NAME}.zip"
    echo "==> Notarizing (usually takes a few minutes)…"
    ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    # Fails if Apple rejected the app, which stops the script here.
    xcrun stapler staple "$APP_BUNDLE"
    # Zip again so the copy to share includes the notarization ticket.
    rm "$ZIP"
    ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP"
    spctl --assess --type execute --verbose "$APP_BUNDLE"
fi

echo "==> Done: $APP_BUNDLE"
