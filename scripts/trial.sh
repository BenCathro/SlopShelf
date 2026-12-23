#!/bin/zsh
# Builds the separate "Slop Shelf Trial" test app, which has its own settings, permissions and data.
#   ./scripts/trial.sh          Build and open it, closing an older copy of the test app first
#   ./scripts/trial.sh build    Build only
#   ./scripts/trial.sh tools    Copy the trial tools in again (a running test app picks up the changes)
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"
APP="$ROOT/dist/Slop Shelf Trial.app"
TOOLS="$HOME/Library/Application Support/SlopShelf Trial/Tools"

copy_tools() {
  local dir
  for dir in trial/*(/); do
    mkdir -p "$TOOLS/${dir:t}"
    cp "$dir"/* "$TOOLS/${dir:t}/"
  done
}

build_app() {
  swift build -c release --arch arm64
  mkdir -p "$APP/Contents/Resources/SlopKit"
  ./scripts/programs.sh "$APP"
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp Sources/SlopWire/*.swift Sources/SlopKit/*.swift Resources/SlopKit/GUIDE.md "$APP/Contents/Resources/SlopKit/"
  mkdir -p "$APP/Contents/Resources/SlopKit/Cookr"
  cp Resources/SlopKit/Cookr/* "$APP/Contents/Resources/SlopKit/Cookr/"
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Slop Shelf Trial</string>
  <key>CFBundleDisplayName</key><string>Slop Shelf Trial</string>
  <key>CFBundleIdentifier</key><string>local.slopshelf.trial</string>
  <key>CFBundleExecutable</key><string>SlopShelf</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Slop Shelf tools you have allowed can control other apps, such as playing music.</string>
  <key>NSMicrophoneUsageDescription</key><string>Slop Shelf tools can capture microphone audio and display live input levels when you enable audio recording tools.</string>
  <key>NSScreenCaptureUsageDescription</key><string>Slop Shelf tools can record displays, windows, regions, and system audio when you use screen recording tools.</string>
  <key>ShelfTrial</key><true/>
</dict></plist>
PLIST
  # Same private certificate as scripts/build.sh, so permissions survive rebuilding
  codesign --force --deep --sign "${CODESIGN_IDENTITY:-D1134DFC30F0009FC97332715FAF8241AA77542A}" "$APP"
}

# Process IDs of every Slop Shelf program, with where each one lives
shelves() { ps -axo pid=,comm= | grep -E '/Contents/MacOS/SlopShelf$' || true; }

# "open" only brings a running copy to the front, so an older build would carry on
close_old_copy() {
  local pids=(${(f)"$(shelves | grep -F "$APP/" | awk '{print $1}')"})
  (( $#pids )) || return 0
  echo "Closing the older trial app"
  kill $pids 2>/dev/null || true
  for _ in {1..50}; do
    [[ -z "$(shelves | grep -F "$APP/" || true)" ]] && return 0
    sleep 0.1
  done
  echo "The older trial app is still open. Quit it, then run this again."; exit 1
}

warn_other_shelves() {
  local others="$(shelves | grep -vF "$APP/" || true)"
  [[ -z "$others" ]] && return 0
  echo "Another Slop Shelf is open and uses the same notch. Quit it from its menu bar icon while you test:"
  echo "$others"
}

case "${1:-run}" in
  build) build_app; copy_tools; echo "Built: $APP" ;;
  tools) copy_tools; echo "Tools copied" ;;
  run) build_app; close_old_copy; copy_tools; open "$APP"; warn_other_shelves ;;
  *) echo "Usage: $0 [build | tools | run]"; exit 2 ;;
esac
