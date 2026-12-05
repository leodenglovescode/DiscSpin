#!/bin/sh
set -eu

cd "$(dirname "$0")"
configuration=${1:-release}
case "$configuration" in
    debug|release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;;
esac
if [ "$#" -gt 0 ]; then shift; fi

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

mkdir -p "$PWD/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
xcrun swift build -c "$configuration" "$@"
binary_dir=$(xcrun swift build -c "$configuration" --show-bin-path "$@")
app="$PWD/dist/DiscSpin.app"
mkdir -p "$PWD/dist"
stage=$(mktemp -d "$PWD/dist/.discspin.XXXXXX")
cleanup() {
    if [ -e "$stage/previous.app" ] && [ ! -e "$app" ]; then
        mv "$stage/previous.app" "$app" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
staged_app="$stage/DiscSpin.app"
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
install -m 755 "$binary_dir/DiscSpin" "$staged_app/Contents/MacOS/DiscSpin"
install -m 644 Resources/Info.plist "$staged_app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$staged_app/Contents/Resources/AppIcon.icns"

if [ -n "${DISCSPIN_DEVELOPER_ID:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$DISCSPIN_DEVELOPER_ID" "$staged_app"
else
    codesign --force --sign - "$staged_app"
fi
codesign --verify --strict "$staged_app"

if [ -e "$app" ]; then mv "$app" "$stage/previous.app"; fi
mv "$staged_app" "$app"
echo "$app"
