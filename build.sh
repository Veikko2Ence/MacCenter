#!/bin/zsh
set -eu
cd "${0:A:h}"
bundle=MacCenter.app/Contents
mkdir -p "$bundle"/{MacOS,Resources} .build/MacCenter.iconset
for cpu in arm64 x86_64; do
  swiftc -O -whole-module-optimization -target "$cpu-apple-macosx15.0" Sources/*.swift -o ".build/MacCenter-$cpu"
done
lipo -create .build/MacCenter-{arm64,x86_64} -output .build/MacCenter
swift Tools/Icon.swift
iconutil -c icns .build/MacCenter.iconset -o "$bundle/Resources/MacCenter.icns"
cp Info.plist "$bundle/"
mv .build/MacCenter "$bundle/MacOS/MacCenter"
codesign --force --sign - MacCenter.app
codesign --verify --strict MacCenter.app
