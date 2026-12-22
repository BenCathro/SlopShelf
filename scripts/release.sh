#!/bin/zsh
# One-command release script: tests, builds SlopShelf.app + zip, tags, pushes, and publishes a GitHub Release.
# Usage: ./scripts/release.sh <version> ["Release notes"]
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

if [[ $# -lt 1 ]]; then
  echo "Usage: ./scripts/release.sh <version> [\"Release notes\"]"
  echo "Example: ./scripts/release.sh 1.1.0 \"Added File Drop Zone, Shortcuts Picker, and YT Music Player\""
  exit 2
fi

VERSION="$1"
NOTES="${2:-Release v$VERSION}"
TAG="v$VERSION"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  echo "Error: unset CODESIGN_IDENTITY. Releases must use the Slop Shelf certificate or everyone loses their permissions."
  exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: GitHub CLI (gh) is required. Install with: brew install gh"
  exit 1
fi

echo "==> 1/5 Running unit tests…"
swift test

echo "==> 2/5 Updating default version in scripts/build.sh to $VERSION…"
/usr/bin/sed -i '' "s/VERSION=\"\${VERSION:-[^}]*}\"/VERSION=\"\${VERSION:-$VERSION}\"/" "$ROOT/scripts/build.sh"

echo "==> 3/5 Building release bundle ($VERSION)…"
VERSION="$VERSION" "$ROOT/scripts/build.sh"

echo "==> 4/5 Committing & tagging $TAG…"
if [[ -n "$(git status --porcelain)" ]]; then
  git add -A
  git commit -m "Release $TAG: $NOTES"
fi
git tag -f "$TAG"
git push origin HEAD
git push -f origin "$TAG"

echo "==> 5/5 Publishing GitHub Release $TAG…"
RELEASE_TITLE="Slop Shelf $VERSION — Beta (should work)"
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "$ROOT/dist/SlopShelf.zip" --clobber
  gh release edit "$TAG" --title "$RELEASE_TITLE" --notes "$NOTES"
else
  gh release create "$TAG" "$ROOT/dist/SlopShelf.zip" \
    --title "$RELEASE_TITLE" \
    --notes "$NOTES"
fi

echo ""
echo "✅ Published Slop Shelf $TAG! Friends will automatically see the update inside the Shelf."
