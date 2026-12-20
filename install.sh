#!/bin/zsh
# Install the latest published version of ReTerm from GitHub.
set -euo pipefail
umask 077
target="$HOME/Applications/ReTerm.app"
backups="$HOME/Library/Application Support/ReTerm/Backups"
mkdir -p "$HOME/Applications"
work="$(mktemp -d "$HOME/Applications/.reterm-install.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
fetch() { /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 "$1" -o "$2"; }
field() { /usr/bin/plutil -extract "$1" raw "$work/release.json"; }
fail() { echo "ReTerm: $1" >&2; exit 1; }

fetch "https://api.github.com/repos/wangmengjames/ReTerm/releases/latest" "$work/release.json"
tag="$(field tag_name)"
[[ "$tag" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' ]] || fail "Unexpected release tag."
i=0
while name="$(field assets.$i.name 2>/dev/null)"; do
    [[ "$name" != 'ReTerm.zip' ]] || break
    i=$((i + 1))
done
[[ "$name" == 'ReTerm.zip' ]] || fail "No release archive found."
expected="$(field assets.$i.digest)"
echo "Downloading ReTerm $tag…"
fetch "https://github.com/wangmengjames/ReTerm/releases/download/$tag/ReTerm.zip" "$work/ReTerm.zip"
actual="$(/usr/bin/shasum -a 256 "$work/ReTerm.zip" | /usr/bin/cut -d' ' -f1)"
[[ "$expected" == "sha256:$actual" ]] || fail "The release checksum did not match."
/usr/bin/ditto -x -k "$work/ReTerm.zip" "$work"
bundle="$work/ReTerm.app/Contents/Info.plist"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$bundle")" == io.github.reterm.ReTerm ]] || fail "Unexpected application."
[[ "v$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$bundle")" == "$tag" ]] || fail "Version mismatch."
/usr/bin/codesign --verify --deep --strict "$work/ReTerm.app"
if [[ -e "$target" ]]; then
    [[ ! -L "$target" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == io.github.reterm.ReTerm ]] || fail "Existing target is not a ReTerm bundle."
    mkdir -p "$backups"
    /usr/bin/ditto -c -k --keepParent "$target" "$work/previous.zip"
    /bin/mv -f "$work/previous.zip" "$backups/previous.zip"
    for pid in $(/usr/bin/pgrep -x ReTerm || true); do
        if [[ "$(/bin/ps -p "$pid" -o comm=)" == "$target/Contents/MacOS/ReTerm" ]]; then
            /bin/kill -TERM "$pid" || true
        fi
    done
    /bin/mv "$target" "$work/previous.app"
fi
if ! /bin/mv "$work/ReTerm.app" "$target" || ! /usr/bin/open "$target"; then
    if [[ -d "$work/previous.app" ]]; then
        [[ ! -d "$target" ]] || /bin/mv "$target" "$work/failed.app"
        /bin/mv "$work/previous.app" "$target"
        /usr/bin/open "$target" || true
    fi
    fail "Installation did not finish. See ~/Library/Application Support/ReTerm/Backups."
fi
echo "Installed ReTerm $tag in ~/Applications."
