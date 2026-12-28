#!/bin/zsh
# Prepare GitHub release assets locally. Never publish or create a tag.
set -eu
cd "${0:A:h}"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ && "$build" =~ ^[0-9]+$ ]] || exit 1
output="dist/releases/$version-$build"
archive="MacCenter-$version-Universal.zip"
mkdir -p dist/releases .build
work=$(mktemp -d .build/release.XXXXXXXX)
trap '/usr/bin/find "$work" -depth -delete' EXIT
./build.sh "$work/package" --release
cp LICENSE "$work/package/"
ditto "Tools/Музыка MacCenter.workflow" "$work/package/Музыка MacCenter.workflow"
ditto -c -k --norsrc "$work/package" "$work/$archive"
Tests/release.sh "$work/$archive"
(cd "$work" && shasum -a 256 "$archive" > SHA256SUMS.txt)
mkdir -p "$output"
mv "$work/$archive" "$work/SHA256SUMS.txt" "$output/"
echo "Готово локально: $output/$archive"
