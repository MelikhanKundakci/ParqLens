#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
UNIVERSAL="${UNIVERSAL:-0}"
DIST="$ROOT/dist"
APP="$ROOT/build/Build/Products/Release/ParqLens.app"
CORE="$APP/Contents/Frameworks/ParqLensCore.framework"
HELPER="$APP/Contents/Helpers/parqlens"
APPEX="$APP/Contents/PlugIns/ParqLensQuickLook.appex"
ENTITLEMENTS="$ROOT/ParqLensQuickLook/ParqLensQuickLook.entitlements"

echo "==> Generating Xcode project"
xcodegen generate >/dev/null

echo "==> Building Release $VERSION ($BUILD_NUMBER), universal=$UNIVERSAL"
BUILD_ARGS=(
  -project ParqLens.xcodeproj
  -scheme ParqLensApp
  -configuration Release
  -derivedDataPath build
  CODE_SIGNING_ALLOWED=NO
  "MARKETING_VERSION=$VERSION"
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
)
if [[ "$UNIVERSAL" == "1" ]]; then
  BUILD_ARGS+=("ARCHS=arm64 x86_64" "ONLY_ACTIVE_ARCH=NO")
fi
xcodebuild "${BUILD_ARGS[@]}" build >/tmp/parqlens-release-build.log 2>&1 || {
  tail -80 /tmp/parqlens-release-build.log
  exit 1
}

[[ -d "$APP" ]] || { echo "error: app not found at $APP"; exit 1; }
[[ -x "$HELPER" ]] || { echo "error: embedded CLI missing at $HELPER"; exit 1; }
[[ -d "$APPEX" ]] || { echo "error: Quick Look extension missing at $APPEX"; exit 1; }

echo "==> Signing inside-out with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$CORE"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$HELPER"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
  --entitlements "$ENTITLEMENTS" "$APPEX"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Verifying bundle hygiene"
CORE_COUNT="$(find "$APP" -name 'ParqLensCore.framework' | wc -l | tr -d ' ')"
[[ "$CORE_COUNT" == "1" ]] || { echo "error: expected one ParqLensCore.framework, found $CORE_COUNT"; exit 1; }
if find "$APP" -type f \( -name '*.debug.dylib' -o -name '*.dSYM' -o -name '*Tests*' -o -path '*Fixtures*' \) | grep -q .; then
  echo "error: debug/test/fixture artifact found in release app"
  exit 1
fi
if otool -L "$HELPER" | grep -Eq 'ParqLensCore|DuckDB'; then
  echo "error: embedded CLI is not standalone"
  exit 1
fi

echo "==> Verifying versions"
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
CORE_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$CORE/Resources/Info.plist")
QL_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APPEX/Contents/Info.plist")
CLI_VERSION=$("$HELPER" --version | awk '{print $2}')
echo "app=$APP_VERSION core=$CORE_VERSION quicklook=$QL_VERSION cli=$CLI_VERSION"
for value in "$APP_VERSION" "$CORE_VERSION" "$QL_VERSION" "$CLI_VERSION"; do
  [[ "$value" == "$VERSION" ]] || { echo "error: version mismatch: expected $VERSION, got $value"; exit 1; }
done

echo "==> Architecture"
lipo -info "$APP/Contents/MacOS/ParqLens" || true
lipo -info "$CORE/Versions/A/ParqLensCore" || true
lipo -info "$HELPER" || true

echo "==> Packaging"
rm -rf "$DIST"
mkdir -p "$DIST"
ZIP="$DIST/ParqLens-$VERSION.zip"
DMG="$DIST/ParqLens-$VERSION.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

DMG_ROOT="$ROOT/build/dmg-root"
rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT"
ditto "$APP" "$DMG_ROOT/ParqLens.app"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create -quiet -volname "ParqLens $VERSION" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG"
rm -rf "$DMG_ROOT"

(
  cd "$DIST"
  shasum -a 256 "ParqLens-$VERSION.zip" "ParqLens-$VERSION.dmg" > checksums.txt
)

echo "==> Release artifacts"
ls -lh "$DIST"
cat "$DIST/checksums.txt"
