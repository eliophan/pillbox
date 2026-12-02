#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || -e "$1" || -L "$1" || ( $# == 2 && "$2" != --disable-sandbox ) ]]; then
    echo "Usage: $0 <new-output-directory> [--disable-sandbox]" >&2
    exit 1
fi

mkdir -p "$1"
output=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."

# Homebrew already sandboxes the build. SwiftPM cannot nest its manifest sandbox inside it.
shift
swift build -c release "$@"
bin=$(swift build -c release "$@" --show-bin-path)
app="$output/Pillbox.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
install -m 755 "$bin/Pillbox" "$bin/pillbox-hook" "$app/Contents/MacOS/"
cp -R "$bin/Pillbox_PillboxApp.bundle" "$app/Contents/Resources/"
install -m 644 LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"

codesign --force --sign - "$app/Contents/MacOS/pillbox-hook"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
