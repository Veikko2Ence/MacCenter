#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
swiftc Sources/{Audio,Center,Dev,DevPage,Dashboard,Files,Metrics,Processes,Tools,Workspace}.swift Tests/Interface.swift -o .build/Interface
.build/Interface
