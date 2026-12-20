#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build"

if [[ ! -d "$BUILD_DIR" ]]; then
    echo "No .build directory to clean."
    exit 0
fi

removed=0
for configuration in debug release; do
    for link in "$BUILD_DIR/$configuration "[0-9]*; do
        [[ -L "$link" ]] || continue
        case "$configuration:$(readlink "$link")" in
            debug:out/Products/Debug|release:out/Products/Release)
                rm "$link"
                removed=$((removed + 1))
                ;;
        esac
    done
done

echo "Removed $removed duplicate SwiftPM build link(s)."
