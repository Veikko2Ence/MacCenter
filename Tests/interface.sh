#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
sources=(Sources/*.swift)
swiftc "${(@)sources:#Sources/App.swift}" Tests/Interface.swift -o .build/Interface
.build/Interface
