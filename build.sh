#!/bin/zsh
# Builds build/ReTerm.app (universal: Apple silicon + Intel).
#   ./build.sh            build only
#   ./build.sh install    build and copy to ~/Applications
#   ./build.sh release    build and create dist/ReTerm.zip for a GitHub release
set -euo pipefail
cd "${0:A:h}"

APP="build/ReTerm.app"
BIN="$APP/Contents/MacOS/ReTerm"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Assets.car is the same icon in asset-catalog form (the macOS Apps view needs it).
# Regenerate with: xcrun actool Resources/Assets.xcassets --compile Resources --platform macosx \
#   --minimum-deployment-target 13.0 --app-icon AppIcon --output-partial-info-plist /dev/null
cp Resources/Assets.car "$APP/Contents/Resources/Assets.car"
ditto GeminiBridge "$APP/Contents/Resources/GeminiBridge"
for arch in arm64 x86_64; do
    swiftc -swift-version 5 -O -target "$arch-apple-macos13.0" -o "build/ReTerm-$arch" Sources/*.swift
done
lipo -create -output "$BIN" build/ReTerm-arm64 build/ReTerm-x86_64
rm -f build/ReTerm-arm64 build/ReTerm-x86_64
# Set both variables to create a notarized Developer ID build. Never silently fall back.
if [[ -n "${RETERM_SIGN_IDENTITY:-}" || -n "${RETERM_NOTARY_PROFILE:-}" ]]; then
    : "${RETERM_SIGN_IDENTITY:?Provide a Developer ID Application identity}"
    : "${RETERM_NOTARY_PROFILE:?Provide a notarytool keychain profile}"
    codesign --force --timestamp --options runtime --sign "$RETERM_SIGN_IDENTITY" \
        --entitlements Resources/ReTerm.entitlements "$APP"
    ditto -c -k --keepParent "$APP" build/notarize.zip
    xcrun notarytool submit build/notarize.zip --keychain-profile "$RETERM_NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
else
    codesign --force --sign - "$APP"
    echo "Ad-hoc signature only (not notarized)."
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP"

case "${1:-}" in
    install)
        mkdir -p "$HOME/Applications"
        rm -rf "$HOME/Applications/ReTerm.app"
        ditto "$APP" "$HOME/Applications/ReTerm.app"
        echo "Installed to $HOME/Applications/ReTerm.app"
        ;;
    release)
        mkdir -p dist
        rm -f dist/ReTerm.zip
        ditto -c -k --keepParent "$APP" dist/ReTerm.zip
        echo "Created dist/ReTerm.zip"
        ;;
esac
