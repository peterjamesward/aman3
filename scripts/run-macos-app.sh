#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT_DIR/scripts/clean-build-links.sh"

TEMP_ROOT="${TMPDIR:-/tmp}"
TEMP_ROOT="${TEMP_ROOT%/}"
if [[ -z "$TEMP_ROOT" ]]; then
    TEMP_ROOT="/tmp"
fi

BUILD_DIR="$(mktemp -d "$TEMP_ROOT/aman3-release-build.XXXXXX")"
cleanup() {
    case "$BUILD_DIR" in
        "$TEMP_ROOT"/aman3-release-build.*) rm -rf "$BUILD_DIR" ;;
    esac
}
trap cleanup EXIT
if [[ "$BUILD_DIR" != "$TEMP_ROOT"/aman3-release-build.* ]]; then
    echo "Unexpected scratch build path: $BUILD_DIR" >&2
    exit 1
fi

swift build --package-path "$ROOT_DIR" --scratch-path "$BUILD_DIR" -c release \
    --disable-index-store
BIN_DIR="$(swift build --package-path "$ROOT_DIR" --scratch-path "$BUILD_DIR" -c release --show-bin-path)"
APP_DIR="$ROOT_DIR/.build/AmanMacApp.app"
ICONSET_DIR="$BUILD_DIR/AmanAppIcon.iconset"
ICON_SOURCE="$ROOT_DIR/Resources/AmanAppIcon.png"

echo "Packaging $APP_DIR..."
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$ICONSET_DIR"
cp "$BIN_DIR/AmanMacApp" "$APP_DIR/Contents/MacOS/AmanMacApp"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

for size in 16 32 128 256 512; do
    retina_size=$((size * 2))
    sips -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    sips -z "$retina_size" "$retina_size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/Aman.icns"
echo "Launching $APP_DIR..."
open "$APP_DIR"
