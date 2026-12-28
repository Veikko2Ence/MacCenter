#!/bin/zsh
set -eu
cd "${0:A:h}"
identityFile="$HOME/Library/Application Support/MacCenter/SigningIdentity"
identity=-
destination=.
if [[ "${2:-}" == --release ]]; then
  source Tools/ReleaseSigning.zsh
  identity=$release_identity
  if ! security find-identity -p codesigning | grep -Fq "$identity"; then
    echo "Нет ключа для подписи релизов MacCenter. ZIP не создан." >&2
    exit 1
  fi
elif [[ -f "$identityFile" ]]; then
  identity=$(<"$identityFile")
  if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]] || ! security find-identity -p codesigning | grep -Fq "$identity"; then
    echo "Не найден сохранённый ключ MacCenter. Сборка остановлена до смены подписи." >&2
    exit 1
  fi
  destination=dist/1.5-Music
fi
app="${1:-$destination}/MacCenter.app"
bundle="$app/Contents"
source Tools/Compile.zsh
mkdir -p "$bundle"/{MacOS,Resources} .build/MacCenter.iconset
for cpu in arm64 x86_64; do
  maccenter_swiftc "$cpu" -O -whole-module-optimization Sources/*.swift -o ".build/MacCenter-$cpu"
done
lipo -create .build/MacCenter-{arm64,x86_64} -output .build/MacCenter
swift Tools/Icon.swift
iconutil -c icns .build/MacCenter.iconset -o "$bundle/Resources/MacCenter.icns"
ditto "Tools/Музыка MacCenter.workflow" "$bundle/Resources/Музыка MacCenter.workflow"
cp Info.plist "$bundle/"
mv .build/MacCenter "$bundle/MacOS/MacCenter"
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
