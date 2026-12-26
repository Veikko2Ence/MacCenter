#!/bin/zsh
set -eu
cd "${0:A:h}"
bundle=MacCenter.app/Contents
mkdir -p "$bundle"/{MacOS,Resources} .build/MacCenter.iconset
swiftc -O -target arm64-apple-macosx26.0 Sources/*.swift -o .build/MacCenter
swift Tools/Icon.swift
iconutil -c icns .build/MacCenter.iconset -o "$bundle/Resources/MacCenter.icns"
cp Info.plist "$bundle/"
cp .build/MacCenter "$bundle/MacOS/"
codesign --force --sign - MacCenter.app
codesign --verify --strict MacCenter.app
