#!/bin/zsh
# Builds "SlopShelf.app" (Apple Silicon, macOS 13+) and a distributable zip.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="${VERSION:-1.3.6}"
BUILD_FILE="$ROOT/scripts/.build_number"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
  if [[ -f "$BUILD_FILE" ]]; then
    PREV_BUILD=$(cat "$BUILD_FILE" | tr -dc '0-9')
    BUILD_NUMBER=$(( ${PREV_BUILD:-0} + 1 ))
  else
    BUILD_NUMBER=1
  fi
fi
OUT="$ROOT/dist"
APP="$OUT/SlopShelf.app"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "Building SlopShelf ($VERSION build $BUILD_NUMBER) for arm64…"
swift build -c release --arch arm64
echo "$BUILD_NUMBER" > "$BUILD_FILE"

BIN="$ROOT/.build/arm64-apple-macosx/release/SlopShelf"
if [[ ! -f "$BIN" ]]; then
  BIN="$ROOT/.build/release/SlopShelf"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/SlopKit"
cp "$BIN" "$APP/Contents/MacOS/SlopShelf"
# Drop debug info: it records the developer's home folder path for every source file
strip -S "$APP/Contents/MacOS/SlopShelf"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# What personal Swift tools are compiled with on the user's Mac, and the guide their coding agent reads
KIT="$APP/Contents/Resources/SlopKit"
cp Sources/SlopWire/*.swift Sources/SlopKit/*.swift Resources/SlopKit/GUIDE.md "$KIT/"
# Compiled the way the app does it, because a missing or broken file here would only show up on someone's Mac
xcrun swiftc -swift-version 5 -typecheck -parse-as-library -target arm64-apple-macosx13.0 "$KIT"/*.swift trial/timr/Tool.swift

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Slop Shelf</string>
  <key>CFBundleDisplayName</key><string>Slop Shelf</string>
  <key>CFBundleIdentifier</key><string>local.slopshelf.app</string>
  <key>CFBundleExecutable</key><string>SlopShelf</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Slop Shelf tools can capture microphone audio and display live input levels when you enable audio recording tools.</string>
  <key>NSScreenCaptureUsageDescription</key><string>Slop Shelf tools can record displays, windows, regions, and system audio when you use screen recording tools.</string>
</dict></plist>
PLIST

# Always sign with the one self-signed "Slop Shelf" certificate, pinned by fingerprint: macOS ties users'
# permissions (Full Disk Access, App Management, etc.) to it, and it carries no personal details.
# Never fall back to "Apple Development", which embeds the developer's email in every download.
# For a local build without the certificate: CODESIGN_IDENTITY=- ./scripts/build.sh
RELEASE_CERT_SHA1="D1134DFC30F0009FC97332715FAF8241AA77542A"
SIGN_ID="${CODESIGN_IDENTITY:-$RELEASE_CERT_SHA1}"
if [[ "$SIGN_ID" == "$RELEASE_CERT_SHA1" ]] \
  && ! security find-identity -p codesigning 2>/dev/null | grep -q "$RELEASE_CERT_SHA1"; then
  echo "Error: the \"Slop Shelf\" signing certificate isn't in your keychain." >&2
  echo "Restore it from your backup (see docs/GITHUB_SETUP.md), or run CODESIGN_IDENTITY=- ./scripts/build.sh for a local-only build." >&2
  exit 1
fi

echo "Signing with: $SIGN_ID"
codesign --force --deep --sign "$SIGN_ID" "$APP"

# Stop before zipping if the download would reveal the developer's home folder or email address
if grep -rqaF "$HOME/" "$APP"; then
  echo "Error: the app contains your home folder path, so the zip was not created." >&2
  rm -f "$OUT/SlopShelf.zip"
  exit 1
fi
SIGNATURE_INFO=$(codesign -dvv "$APP" 2>&1)
if printf '%s\n' "$SIGNATURE_INFO" | grep '^Authority=' | grep -q '@'; then
  echo "Error: this signature contains an email address, so the zip was not created." >&2
  rm -f "$OUT/SlopShelf.zip"
  exit 1
fi

mkdir -p "$OUT"
rm -f "$OUT/SlopShelf.zip"
ditto -c -k --keepParent "$APP" "$OUT/SlopShelf.zip"

echo "Built: $APP"
echo "Zip:   $OUT/SlopShelf.zip"
