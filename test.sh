#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
export TEST_PYTHON=$(xcrun --find python3)
cpu=${1:-$(uname -m)}
swiftc -target "$cpu-apple-macosx15.0" Sources/{Processes,Dev,Files,Metrics,Audio,QuickLogic,Workspace}.swift Tests/main.swift -o ".build/tests-$cpu"
arch -"$cpu" ".build/tests-$cpu"
echo "MacCenter tests OK ($cpu)"
