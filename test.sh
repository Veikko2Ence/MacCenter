#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
swiftc Sources/{Processes,Files,Metrics,Audio,Workspace}.swift Tests/main.swift -o .build/tests
.build/tests
echo "MacCenter tests OK"
