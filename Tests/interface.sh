#!/bin/zsh
set -eu
cd "${0:A:h:h}"
source Tools/Compile.zsh
mkdir -p .build
sources=(Sources/*.swift)
maccenter_swiftc "$(uname -m)" "${(@)sources:#Sources/App.swift}" Tests/Interface.swift -o .build/Interface
.build/Interface
