#!/bin/sh
# Builds Lyricar for a real iPhone without an Apple account and packs it as an IPA that a
# sideloading tool (Sideloadly) signs later. Needs macOS with Xcode 26 and XcodeGen;
# .github/workflows/build-ipa.yml runs it on GitHub.
#
# Settings come from the environment, through scripts/setup.sh:
#   LYRICAR_BUNDLE_PREFIX   reverse-DNS prefix for the bundle IDs and the App Group
#   SPOTIFY_CLIENT_ID       public client ID; without it the app builds but cannot sign in
#
# Output: build/Lyricar-unsigned.ipa and build/Lyricar-unsigned.ipa.sha256
set -eu
cd "$(dirname "$0")/.."

IPA=Lyricar-unsigned.ipa
LOG=build/build-ipa.log
APP=build/Build/Products/Release-iphoneos/Lyricar.app
WIDGETS="$APP/PlugIns/LyricarWidgets.appex"

fail() { echo "error: $1" >&2; exit 1; }

# The client ID is public, but a client secret has the same shape: 32 hex characters.
# The check catches a wrong paste, not a secret, so docs must say which one to use.
if [ -n "${SPOTIFY_CLIENT_ID:-}" ]; then
  printf '%s' "$SPOTIFY_CLIENT_ID" | grep -Eq '^[0-9A-Za-z]{32}$' || fail "SPOTIFY_CLIENT_ID must be 32 letters and digits"
fi

rm -rf build/Payload "build/$IPA" "build/$IPA.sha256" "$APP"
mkdir -p build
sh scripts/setup.sh --no-generate
xcodegen generate

echo "Building for iPhone (Release)..."
if ! xcodebuild -project Lyricar.xcodeproj -scheme Lyricar -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -20 >&2 || true
  tail -20 "$LOG" >&2
  fail "xcodebuild failed"
fi

[ -d "$WIDGETS" ] || fail "the widget extension is missing from the app"
for bundle in "$APP" "$WIDGETS"; do
  # Without this index iOS does not find the widget buttons and widget settings.
  [ -d "$bundle/Metadata.appintents" ] || fail "no App Intents metadata in $bundle"
done

# A build without signing carries no entitlements, so the sideloading tool would not know
# that the app and its widgets share an App Group. An ad-hoc signature (no certificate)
# records it. The CarPlay entitlement stays out: a free Apple ID cannot sign it.
GROUP="$(plutil -extract LyricarAppGroup raw -o - "$APP/Info.plist")"
case "$GROUP" in
  group.?*.lyricar) ;;
  *) fail "unexpected App Group: $GROUP" ;;
esac
ENT=build/ipa.entitlements
cat > "$ENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
</dict></plist>
PLIST
# Inside out: signing the app seals the extension.
for bundle in "$WIDGETS" "$APP"; do
  codesign --force --sign - --entitlements "$ENT" "$bundle"
  codesign -d --entitlements - --xml "$bundle" 2>/dev/null | grep -qF "$GROUP" || fail "App Group missing from $bundle"
done

mkdir -p build/Payload
cp -R "$APP" build/Payload/
(cd build && zip -qry "$IPA" Payload && shasum -a 256 "$IPA" > "$IPA.sha256")
rm -rf build/Payload

echo "Bundle ID: $(plutil -extract CFBundleIdentifier raw -o - "$APP/Info.plist")"
echo "App Group: $GROUP"
echo "Built build/$IPA"
