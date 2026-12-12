#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  VERSION=$(awk -F'"' '/MARKETING_VERSION:/ { print $2; exit }' project.yml)
fi
if [[ -z "$VERSION" ]]; then
  echo "usage: $0 <version> [sha256]" >&2
  exit 2
fi

SHA="${2:-}"

ZIP="$ROOT/dist/ParqLens-$VERSION.zip"
CHECKSUMS="$ROOT/dist/checksums.txt"
TAP_DIR="${TAP_DIR:-$ROOT/homebrew-tap}"
CASK="$TAP_DIR/Casks/parqlens.rb"

if [[ -z "$SHA" ]]; then
  [[ -f "$ZIP" ]] || { echo "error: missing $ZIP; run scripts/package-release.sh first" >&2; exit 1; }
  [[ -f "$CHECKSUMS" ]] || { echo "error: missing $CHECKSUMS" >&2; exit 1; }
  SHA=$(awk -v name="ParqLens-$VERSION.zip" '$2 == name { print $1 }' "$CHECKSUMS")
fi
[[ -n "$SHA" ]] || { echo "error: no checksum for ParqLens-$VERSION.zip" >&2; exit 1; }
mkdir -p "$TAP_DIR/Casks"
cat > "$CASK" <<EOF
cask "parqlens" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/MelikhanKundakci/ParqLens/releases/download/v#{version}/ParqLens-#{version}.zip"
  name "ParqLens"
  desc "Native macOS tabular data explorer powered by DuckDB"
  homepage "https://github.com/MelikhanKundakci/ParqLens"

  depends_on macos: :sonoma

  app "ParqLens.app"
  binary "#{appdir}/ParqLens.app/Contents/Helpers/parqlens"

  zap trash: [
    "~/Library/Preferences/com.parqlens.app.plist",
    "~/Library/Caches/com.parqlens.app",
    "~/Library/Saved Application State/com.parqlens.app.savedState",
  ]

  caveats <<~EOS
    ParqLens is ad-hoc signed and not notarized.

    macOS 15+ first launch:
      1. Open ParqLens once.
      2. Open System Settings -> Privacy & Security.
      3. Choose "Open Anyway" for ParqLens.

    Or explicitly remove quarantine for the installed app:
      xattr -dr com.apple.quarantine /Applications/ParqLens.app

    If Gatekeeper kills the bundled parqlens CLI helper after a Homebrew
    install, the same quarantine removal is required:
      xattr -dr com.apple.quarantine /Applications/ParqLens.app

    Quick Look is scoped to Parquet, JSONL/NDJSON, DuckDB, and SQLite.
    macOS keeps its native CSV/TSV preview. The ad-hoc Quick Look extension
    may show a one-time unverified-extension prompt.

    Official Homebrew cask support requires Developer ID notarization.
  EOS
end
EOF

cat > "$TAP_DIR/README.md" <<EOF
# MelikhanKundakci Homebrew Tap

Personal tap for [ParqLens](https://github.com/MelikhanKundakci/ParqLens).

\`\`\`bash
brew tap melikhankundakci/tap
brew trust --cask melikhankundakci/tap/parqlens
brew install --cask parqlens
\`\`\`

Homebrew 7 requires explicit trust for third-party taps. Trust only this cask,
not the whole tap.

This is not an official Homebrew cask. ParqLens 1.0.0 is ad-hoc signed and not
notarized; see the cask caveats for the macOS first-launch and Quick Look notes.
EOF

echo "Wrote $CASK"
echo "SHA256 $SHA"
