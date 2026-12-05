#!/bin/sh
set -eu

cd "$(dirname "$0")"
app="$PWD/dist/DiscSpin.app"
dmgbuild="${DISCSPIN_DMGBUILD:-dmgbuild}"
if ! command -v "$dmgbuild" >/dev/null 2>&1; then
    echo "Install dmgbuild or set DISCSPIN_DMGBUILD to its executable." >&2
    exit 1
fi
if [ ! -d "$app" ]; then
    echo "Build DiscSpin.app with ./build-app.sh release first." >&2
    exit 1
fi
codesign --verify --strict "$app"

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
architectures=$(xcrun lipo -archs "$app/Contents/MacOS/DiscSpin")
case "$architectures" in
    "x86_64 arm64"|"arm64 x86_64") variant=universal ;;
    arm64|x86_64) variant="$architectures" ;;
    *) echo "Unsupported app architecture list: $architectures" >&2; exit 1 ;;
esac

stage=$(mktemp -d "$PWD/dist/.dmg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
dmg="DiscSpin-$version-$variant.dmg"
"$dmgbuild" -s "$PWD/packaging/dmg-settings.py" \
    -D "app=$app" -D "assets=$PWD/packaging" "DiscSpin" "$stage/$dmg"
hdiutil verify "$stage/$dmg"
mv "$stage/$dmg" "$PWD/dist/$dmg"
(cd dist && shasum -a 256 "$dmg" > "$dmg.sha256")
echo "$PWD/dist/$dmg"
