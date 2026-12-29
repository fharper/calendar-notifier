#!/bin/bash
# Builds CalendarNotifier.app next to this script.
# A test build gets its own bundle ID, app group and Keychain item, so it never shares the installed app's
# menubar setting, permissions, settings or sign-in. --release builds the real app.
set -euo pipefail

cd "$(dirname "$0")"

APP="CalendarNotifier.app"
BUNDLE_ID="dev.fred.calendar-notifier"
[[ "${1:-}" == "--release" ]] || BUNDLE_ID="${BUNDLE_ID}.dev"

# Sign with the first codesigning identity in the keychain, or ad-hoc if there is none.
# Keep it stable: the Keychain trusts the app by its signature, and a new one makes macOS
# ask again before the app can read its saved sign-in.
if [[ -z "${SIGN_ID:-}" ]]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null \
             | sed -n 's/.*"\(.*\)"/\1/p' | head -1)"
  SIGN_ID="${SIGN_ID:--}"
fi
# A renewed certificate has the name of the one it replaces, and codesign refuses a name that
# matches two identities. So codesign gets the hash of the first identity with that name.
SIGN_HASH="$(security find-identity -v -p codesigning 2>/dev/null \
             | awk -v name="\"${SIGN_ID}\"" 'index($0, name) { print $2 }' | head -1)"
SIGN_HASH="${SIGN_HASH:-$SIGN_ID}"

if [[ ! -f AppIcon.icns ]]; then
  echo "==> AppIcon.icns missing, generating it"
  ./make_icon.sh
fi

echo "==> Compiling"
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

echo "==> Assembling ${APP}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/CalendarNotifier" "$APP/Contents/MacOS/CalendarNotifier"
cp Info.plist "$APP/Contents/Info.plist"
if [[ "${1:-}" != "--release" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${BUNDLE_ID}" \
    -c "Set :CFBundleName Calendar Notifier Dev" \
    -c "Set :CFBundleDisplayName Calendar Notifier Dev" "$APP/Contents/Info.plist"
fi
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The macOS sounds, for the Settings window: notifications only play sounds from the app or its app group folder.
cp /System/Library/Sounds/*.aiff "$APP/Contents/Resources/"

# The app group folder keeps the sound files added in Settings. Its name starts with the signing team's ID,
# so an ad-hoc build has none and can't add sound files.
TEAM_ID=""
if [[ "$SIGN_ID" != "-" ]]; then
  TEAM_ID="$(security find-certificate -c "$SIGN_ID" -p | openssl x509 -noout -subject -nameopt multiline \
             | sed -n 's/^ *organizationalUnitName *= *//p' | head -1)"
fi

echo "==> Signing as: ${SIGN_ID}"
if [[ -n "$TEAM_ID" ]]; then
  GROUP="${TEAM_ID}.${BUNDLE_ID}"
  echo "==> App group: ${GROUP}"
  /usr/libexec/PlistBuddy -c "Add :AppGroup string ${GROUP}" "$APP/Contents/Info.plist"
  mkdir -p build
  cat > build/entitlements.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.application-groups</key>
  <array><string>${GROUP}</string></array>
</dict>
</plist>
EOF
  codesign --force --options runtime --entitlements build/entitlements.plist --sign "$SIGN_HASH" "$APP"
else
  codesign --force --options runtime --sign "$SIGN_HASH" "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"

echo "==> Done: $(pwd)/${APP}"
