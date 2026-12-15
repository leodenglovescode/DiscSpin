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
build_binary() {
    architecture=$1
    target=$2
    shift 2
    set -- --scratch-path "$PWD/.build/app-$architecture" --triple "$target" \
        -Xswiftc -target -Xswiftc "$target" -Xcc -target -Xcc "$target" \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks "$@"
    xcrun swift build -c "$configuration" "$@" >&2
    xcrun swift build -c "$configuration" --show-bin-path "$@"
}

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
executable="$staged_app/Contents/MacOS/DiscSpin"
if [ "${DISCSPIN_UNIVERSAL:-0}" = 1 ]; then
    arm_dir=$(build_binary arm64 arm64-apple-macosx11.0 "$@")
    intel_dir=$(build_binary x86_64 x86_64-apple-macosx10.15 "$@")
    xcrun lipo -create "$arm_dir/DiscSpin" "$intel_dir/DiscSpin" -output "$executable"
    chmod 755 "$executable"
else
    architecture=$(uname -m)
    case "$architecture" in
        arm64) target=arm64-apple-macosx11.0 ;;
        x86_64) target=x86_64-apple-macosx10.15 ;;
        *) echo "Unsupported architecture: $architecture" >&2; exit 1 ;;
    esac
    binary_dir=$(build_binary "$architecture" "$target" "$@")
    install -m 755 "$binary_dir/DiscSpin" "$executable"
fi
install -m 644 Resources/Info.plist "$staged_app/Contents/Info.plist"
if [ -n "${DISCSPIN_DISCORD_APPLICATION_ID:-}" ]; then
    case "$DISCSPIN_DISCORD_APPLICATION_ID" in
        *[!0-9]*) echo "Discord Application ID must contain only digits." >&2; exit 2 ;;
    esac
    /usr/libexec/PlistBuddy -c "Add :DiscordApplicationID string $DISCSPIN_DISCORD_APPLICATION_ID" \
        "$staged_app/Contents/Info.plist"
fi
install -m 644 Resources/AppIcon.icns "$staged_app/Contents/Resources/AppIcon.icns"
install -m 644 Resources/libhdcd-LICENSE.txt "$staged_app/Contents/Resources/libhdcd-LICENSE.txt"

# Catalina and Big Sur use the Swift Concurrency runtime shipped in the Xcode toolchain.
swift_bin=$(dirname "$(xcrun --find swiftc)")
frameworks="$staged_app/Contents/Frameworks"
mkdir -p "$frameworks"
runtime="$frameworks/libswift_Concurrency.dylib"
install -m 755 "$swift_bin/../lib/swift-5.5/macosx/libswift_Concurrency.dylib" "$runtime"

if [ -n "${DISCSPIN_DEVELOPER_ID:-}" ]; then
    codesign --force --timestamp --sign "$DISCSPIN_DEVELOPER_ID" "$runtime"
    codesign --force --options runtime --timestamp --sign "$DISCSPIN_DEVELOPER_ID" "$staged_app"
else
    codesign --force --sign - "$runtime"
    codesign --force --sign - "$staged_app"
fi
codesign --verify --deep --strict "$staged_app"

if [ -e "$app" ]; then mv "$app" "$stage/previous.app"; fi
mv "$staged_app" "$app"
echo "$app"
