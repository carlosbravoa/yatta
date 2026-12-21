#!/bin/bash
# Builds a signed, notarized and stapled universal disk image, ready to publish.
#
# Run on a Mac whose keychain holds a "Developer ID Application" certificate.
# One-time setup:
#
#   brew install node rustup
#   "$(brew --prefix rustup)/bin/rustup" toolchain install stable --profile minimal \
#     --target aarch64-apple-darwin --target x86_64-apple-darwin
#   xcrun notarytool store-credentials topwork --apple-id <Apple ID> --team-id <team>
#
# The notary profile belongs to the developer account rather than to one app;
# set NOTARY_PROFILE to use another name.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
NOTARY_PROFILE="${NOTARY_PROFILE:-topwork}"

# Homebrew's own rust has no Intel target, so rustup's has to come first.
if rustup_dir="$(brew --prefix rustup 2>/dev/null)" && [ -d "$rustup_dir/bin" ]; then
  export PATH="$rustup_dir/bin:$PATH"
fi

# Overrides the ad-hoc identity in tauri.macos.conf.json; tauri adds the
# hardened runtime and timestamp that notarization asks for.
APPLE_SIGNING_IDENTITY="${APPLE_SIGNING_IDENTITY:-$(security find-identity -v -p codesigning |
  sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)}"
if [ -z "$APPLE_SIGNING_IDENTITY" ]; then
  echo "No Developer ID Application certificate in the keychain." >&2
  exit 2
fi
export APPLE_SIGNING_IDENTITY

# Checked first: finding out after the build wastes the build.
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null; then
  echo "Notary profile \"$NOTARY_PROFILE\" did not work; see the top of this script." >&2
  exit 2
fi

VERSION="$(node -p 'require("./src-tauri/tauri.conf.json").version')"
BUNDLE=src-tauri/target/universal-apple-darwin/release/bundle
DMG="$BUNDLE/dmg/yatta_${VERSION}_universal.dmg"

# CI=true skips arranging the image's window through Finder, which needs a
# person to grant permission.
CI=true npm run tauri -- build --target universal-apple-darwin --bundles app,dmg
codesign --verify --deep --strict "$BUNDLE/macos/yatta.app"

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m | tee "$LOG"
if ! grep -q "status: Accepted" "$LOG"; then
  id="$(awk '/^ *id:/ {print $2; exit}' "$LOG")"
  [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE"
  exit 1
fi
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -vv "$DMG"

echo
echo "Ready: $DMG"
echo "Publish with: gh release upload v$VERSION $DMG --clobber"
