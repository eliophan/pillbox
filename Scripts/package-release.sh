#!/bin/bash
set -euo pipefail

if [[ $# != 1 || -e "$1" || -L "$1" ]]; then
    echo "Usage: $0 <new-output-directory>" >&2
    exit 1
fi

root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"
output=$(cd "$1" && pwd)

app=$(bash "$root/Scripts/package-app.sh" "$output/build" | tail -n 1)
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
archive="$output/Pillbox-$version.zip"

ditto -c -k --keepParent "$app" "$archive"
echo "$archive"
shasum -a 256 "$archive"
