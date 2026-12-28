#!/bin/zsh
set -eu
cd "${0:A:h}"
source Tools/Compile.zsh
mkdir -p .build
export TEST_PYTHON=$(xcrun --find python3)
cpu=${1:-$(uname -m)}
maccenter_swiftc "$cpu" Sources/{Processes,Dev,Files,Performance,Metrics,MusicSource,Spectrum,Audio,QuickLogic,Workspace}.swift Tests/main.swift -o ".build/tests-$cpu"
arch -"$cpu" ".build/tests-$cpu"
echo "MacCenter tests OK ($cpu)"
