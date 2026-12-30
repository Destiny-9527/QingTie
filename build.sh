#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-local}
mkdir -p .build dist
arch=$(uname -m)
flags=(-swift-version 5 -target "$arch-apple-macosx15.0" -parse-as-library)
target="$arch-apple-macosx15.0"
helperFlags=("${flags[@]}")
toolkit=".build/tool-link-$target"
bash Vendor/ToolLink/Tools/build-library.sh "$toolkit" "$target"
flags+=(-I "$toolkit" -L "$toolkit" -lToolLinkKit)
if [[ "$mode" == test ]]; then
    if [[ "${2:-}" == --benchmark ]]; then flags+=(-O -whole-module-optimization); fi
    swiftc "${flags[@]}" -D TESTING Sources/*.swift Helper/RecoveryState.swift Tests/*.swift -o .build/Tests
    .build/Tests "${2:-}"
    exit 0
fi
case "$mode" in
    local)
        identity=${QT_SIGNING_ID:-}
        if [[ -z "$identity" ]]; then
            identity=$(security find-identity -v -p codesigning | awk '$3=="\"Apple" && $4=="Development:"{print $2}' | sort -u)
            if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
                echo "本机签名需要唯一的 Apple Development 身份或 QT_SIGNING_ID。临时签名可用 ./build.sh preview。"; exit 1
            fi
        fi
        root=dist
        ;;
    preview) identity=-; root=.build/preview ;;
    *) echo "用法 ./build.sh [local|preview|test]"; exit 2 ;;
esac
mkdir -p "$root" .build/AppIcon.iconset
stage=$(mktemp -d "$PWD/.build/tmp.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/轻贴.app"
mkdir -p "$app/Contents/"{Resources,MacOS,Library/LaunchAgents}
swift Tools/Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/"
identifier=$(plutil -extract CFBundleIdentifier raw Info.plist)
if [[ "$mode" == preview ]];then
    identifier="$identifier.preview"
    plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
fi
cp Helper/*.plist "$app/Contents/Library/LaunchAgents/"
plutil -lint "$app/Contents/Info.plist" "$app/Contents/Library/LaunchAgents/"*.plist
swiftc "${helperFlags[@]}" -O -whole-module-optimization Helper/*.swift -o "$app/Contents/MacOS/QingTieRecovery"
swiftc "${flags[@]}" -O -whole-module-optimization Sources/*.swift Helper/RecoveryState.swift -o "$app/Contents/MacOS/QingTie"
codesign --force --sign "$identity" --identifier local.qingtie.recovery "$app/Contents/MacOS/QingTieRecovery"
codesign --force --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
if [[ "$mode" == local ]];then
    codesign --verify -R='identifier "local.qingtie.clipboard" and anchor apple generic' "$app"
fi
out="$root/轻贴.app"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
zip="QingTie-$version-macOS-$arch.zip"
ditto -c -k --keepParent --norsrc "$app" "$stage/$zip"
if [[ -e "$out" ]];then
    codesign --verify -R="identifier \"$identifier\"" "$out"
    if [[ "$mode" == local ]]; then
        requirement=$(codesign -d -r- "$out" 2>&1 | sed -n 's/^designated => //p')
        [[ -n "$requirement" ]]
        codesign --verify -R="$requirement" "$app"
    fi
    ditto -c -k --keepParent --norsrc "$out" ".build/previous-$mode.zip"
    mv "$out" "$stage/previous.app"
fi
if ! mv "$app" "$out"; then
    if [[ -d "$stage/previous.app" ]];then mv "$stage/previous.app" "$out";fi
    exit 1
fi
mv "$stage/$zip" "$root/"
(cd "$root" && shasum -a 256 "$zip" > SHA256SUMS.txt)
echo "构建成功 $out"
