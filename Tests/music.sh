#!/bin/zsh
set -eu
cd "${0:A:h:h}"
source Tools/Compile.zsh
app=.build/MusicSilence.app
mkdir -p "$app/Contents/MacOS"
cp Tests/Music/Info.plist "$app/Contents/"
swiftc Tests/Music/MusicSilence.swift -o "$app/Contents/MacOS/MusicSilence"
codesign --force --sign - "$app"
maccenter_swiftc "$(uname -m)" Sources/{Audio,MusicSource,Processes}.swift Tests/Music/OutputProbe.swift -o .build/OutputProbe
.build/OutputProbe
