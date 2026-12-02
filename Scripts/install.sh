#!/bin/bash
set -euo pipefail

# Release maintainers update both values using the tagged source archive.
version=0.1.2
sha256=e459a377d96cd0d7cb4f96de48243e565e911a4f1d86e7be672b00249f887f0e

fail() { printf 'Pillbox: %s\n' "$*" >&2; exit 1; }

[[ $# == 0 ]] || fail "Usage: bash install.sh"
[[ $(uname -s) == Darwin ]] || fail "macOS 15 or later is required."
macos=$(sw_vers -productVersion)
[[ ${macos%%.*} -ge 15 ]] || fail "macOS 15 or later is required."
sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || fail "Install Xcode with the macOS 26 SDK or later."
[[ ${sdk%%.*} -ge 26 ]] || fail "Xcode with the macOS 26 SDK or later is required."

applications="$HOME/Applications"
destination="$applications/Pillbox.app"
mkdir -p "$applications"
lock="$applications/.pillbox-install.lock"
mkdir "$lock" 2>/dev/null || fail "Another installer is running, or $lock was left behind."
work=
backup=
cleanup() {
    if [[ -n "$backup" && -d "$backup" && ! -e "$destination" && ! -L "$destination" ]]; then
        if ! mv "$backup" "$destination"; then
            printf 'Restore Pillbox from %s\n' "$backup" >&2
            work=
        fi
    fi
    if [[ -n "$work" ]]; then rm -rf -- "$work"; fi
    rmdir "$lock" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read_bundle() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/Contents/Info.plist"; }
if [[ -e "$destination" || -L "$destination" ]]; then
    [[ ! -L "$destination" && -d "$destination" ]] || fail "Refusing to replace $destination."
    [[ $(read_bundle CFBundleIdentifier "$destination" 2>/dev/null) == com.eliophan.pillbox ]] ||
        fail "The existing app at $destination is not Pillbox."
    installed=$(read_bundle CFBundleShortVersionString "$destination") || fail "Could not read the installed version."
    [[ $installed =~ ^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$ ]] || fail "Unrecognized installed version: $installed."
    IFS=. read -r old_major old_minor old_patch <<< "$installed"
    IFS=. read -r new_major new_minor new_patch <<< "$version"
    if (( 10#$old_major > 10#$new_major ||
          (10#$old_major == 10#$new_major && 10#$old_minor > 10#$new_minor) ||
          (10#$old_major == 10#$new_major && 10#$old_minor == 10#$new_minor && 10#$old_patch > 10#$new_patch) )); then
        fail "Pillbox $installed is newer than this installer ($version)."
    fi
fi

work=$(mktemp -d "$applications/.pillbox-build.XXXXXX")
archive="$work/source.tar.gz"
curl --fail --location --silent --show-error --proto '=https' --proto-redir '=https' \
    "https://github.com/eliophan/pillbox/archive/refs/tags/v$version.tar.gz" -o "$archive"
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 -c -
mkdir "$work/source"
tar -xzf "$archive" -C "$work/source" --strip-components 1
bash "$work/source/Scripts/package-app.sh" "$work/package"
app="$work/package/Pillbox.app"
[[ $(read_bundle CFBundleIdentifier "$app") == com.eliophan.pillbox &&
   $("$app/Contents/MacOS/Pillbox" --version) == "$version" ]] || fail "The built app does not match the requested version."

if [[ -d "$destination" ]]; then
    backup="$work/previous.app"
    mv "$destination" "$backup"
fi
mv "$app" "$destination"
printf 'Installed Pillbox %s at %s\nOpen it with: open "%s"\n' "$version" "$destination" "$destination"
