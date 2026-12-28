#!/bin/zsh
set -eu
cd "${0:A:h:h}"
source Tools/ReleaseSigning.zsh
check=$(mktemp -d)
trap '/usr/bin/find "$check" -depth -delete' EXIT
ditto -x -k "$1" "$check"
app="$check/MacCenter.app"
verify_release_signature "$app"
architectures=" $(lipo -archs "$app/Contents/MacOS/MacCenter") "
[[ "$architectures" == *" arm64 "* && "$architectures" == *" x86_64 "* ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$(plutil -extract CFBundleShortVersionString raw Info.plist)" ]]
[[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" == "$(plutil -extract CFBundleVersion raw Info.plist)" ]]
