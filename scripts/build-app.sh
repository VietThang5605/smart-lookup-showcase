#!/bin/zsh
# Builds "build/Smart Lookup.app" from the Swift package.
#
# Signing: uses SIGN_IDENTITY if set, else the "Smart Lookup Dev" certificate if the keychain has
# one, else an ad-hoc signature. macOS ties the Accessibility grant to the signature, so an ad-hoc
# build loses the grant whenever the code changes. See "Signing" in docs/guide.md.
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release --product SmartLookup
BIN="$(swift build -c release --show-bin-path)/SmartLookup"
APP="build/Smart Lookup.app"

mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Replace rather than overwrite in place, so a running copy is not corrupted.
cp "$BIN" "$APP/Contents/MacOS/SmartLookup.new"
mv -f "$APP/Contents/MacOS/SmartLookup.new" "$APP/Contents/MacOS/SmartLookup"

DEV_IDENTITY="Smart Lookup Dev"
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  # A self-signed certificate is untrusted, so it is not listed with -v, but it can still sign.
  if security find-identity -p codesigning | grep -qF "\"$DEV_IDENTITY\""; then
    IDENTITY="$DEV_IDENTITY"
  else
    IDENTITY="-"
    echo "No \"$DEV_IDENTITY\" certificate: signing ad hoc. Accessibility must be granted again after code changes."
  fi
fi
# The hardened runtime keeps other programs from loading code into the app, which could then use its
# Accessibility permission and read its keys.
codesign --force --options runtime --sign "$IDENTITY" "$APP"
echo "Built $APP"
