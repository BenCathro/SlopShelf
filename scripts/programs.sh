#!/bin/zsh
# Puts the built code into an app: programs.sh <App.app>. Used by build.sh and trial.sh, before signing.
set -euo pipefail
cd "${0:A:h:h}"
CONTENTS="$1/Contents"
LIB="$(swift build -c release --arch arm64 --show-bin-path)/libSlopShelfMain.dylib"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Frameworks"

# Each is replaced by rename: overwriting a signed program in place makes macOS refuse to run it
cp "$LIB" "$CONTENTS/Frameworks/new"
# Drop debug info: it records the developer's home folder path for every source file
strip -S "$CONTENTS/Frameworks/new" 2>/dev/null
install_name_tool -id @rpath/libSlopShelfMain.dylib "$CONTENTS/Frameworks/new" 2>/dev/null
codesign --force --sign - "$CONTENTS/Frameworks/new" 2>/dev/null
mv -f "$CONTENTS/Frameworks/new" "$CONTENTS/Frameworks/libSlopShelfMain.dylib"

launcher() {
  cp "$CONTENTS/MacOS/new" "$CONTENTS/MacOS/copy"
  mv -f "$CONTENTS/MacOS/copy" "$CONTENTS/MacOS/$1"
}
xcrun clang -Os -arch arm64 -mmacosx-version-min=13.0 scripts/Launcher.c "$CONTENTS/Frameworks/libSlopShelfMain.dylib" \
  -Wl,-rpath,@executable_path/../Frameworks -o "$CONTENTS/MacOS/new"
launcher SlopShelf
# The app says which tools it has, so this can't fall out of step
"$CONTENTS/MacOS/SlopShelf" --program-names | while IFS= read -r name; do launcher "$name"; done
rm "$CONTENTS/MacOS/new"
