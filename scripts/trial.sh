#!/bin/zsh
# Builds the separate "Slop Shelf Trial" test app, which has its own settings, permissions and data.
#   ./scripts/trial.sh          Build and open it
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
  local bin="$(swift build -c release --arch arm64 --show-bin-path)"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/SlopKit"
  # Replace by rename: overwriting a signed program in place makes macOS refuse to run it
  cp "$bin/SlopShelf" "$APP/Contents/MacOS/SlopShelf.new"
  mv -f "$APP/Contents/MacOS/SlopShelf.new" "$APP/Contents/MacOS/SlopShelf"
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp Sources/SlopWire/*.swift Sources/SlopKit/*.swift Resources/SlopKit/GUIDE.md "$APP/Contents/Resources/SlopKit/"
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
  <key>ShelfTrial</key><true/>
</dict></plist>
PLIST
  # Same private certificate as scripts/build.sh, so permissions survive rebuilding
  codesign --force --sign "${CODESIGN_IDENTITY:-D1134DFC30F0009FC97332715FAF8241AA77542A}" "$APP"
}

case "${1:-run}" in
  build) build_app; copy_tools; echo "Built: $APP" ;;
  tools) copy_tools; echo "Tools copied" ;;
  run) build_app; copy_tools; open "$APP" ;;
  *) echo "Usage: $0 [build | tools | run]"; exit 2 ;;
esac
