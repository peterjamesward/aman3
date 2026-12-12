#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$ROOT_DIR" -c release
BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c release --show-bin-path)"
APP_DIR="$ROOT_DIR/.build/AmanMacApp.app"

mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BIN_DIR/AmanMacApp" "$APP_DIR/Contents/MacOS/AmanMacApp"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
open "$APP_DIR"
