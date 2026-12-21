#!/bin/zsh
# Builds "SlopShelf.app" (Apple Silicon, macOS 13+) and a distributable zip.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="${VERSION:-1.3.3}"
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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SlopShelf"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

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

# Prefer a stable signing identity so macOS TCC permissions (Full Disk Access, App Management, etc.)
# survive rebuilds and auto-updates. Order: explicit CODESIGN_IDENTITY -> Developer ID Application ->
# Apple Development -> ad-hoc ("-").
if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  SIGN_ID="$CODESIGN_IDENTITY"
  SIGN_LABEL="$CODESIGN_IDENTITY"
else
  IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null || true)
  SIGN_LINE=$(printf '%s\n' "$IDENTITIES" | grep -m1 '"Developer ID Application:' || true)
  if [[ -z "$SIGN_LINE" ]]; then
    SIGN_LINE=$(printf '%s\n' "$IDENTITIES" | grep -m1 '"Apple Development:' || true)
  fi
  if [[ -n "$SIGN_LINE" ]]; then
    SIGN_ID=$(printf '%s\n' "$SIGN_LINE" | awk '{print $2}')
    SIGN_LABEL=$(printf '%s\n' "$SIGN_LINE" | sed -E 's/.*"([^"]+)".*/\1/')
  else
    SIGN_ID="-"
    SIGN_LABEL="ad-hoc (-)"
  fi
fi

echo "Signing with: $SIGN_LABEL"
codesign --force --deep --sign "$SIGN_ID" "$APP"

mkdir -p "$OUT"
rm -f "$OUT/SlopShelf.zip"
ditto -c -k --keepParent "$APP" "$OUT/SlopShelf.zip"

echo "Built: $APP"
echo "Zip:   $OUT/SlopShelf.zip"
