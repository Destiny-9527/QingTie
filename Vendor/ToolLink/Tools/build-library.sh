#!/bin/bash
# 直接调用 swiftc 的工程使用与应用相同的 SDK、架构和部署目标。
set -euo pipefail
package="$(cd "$(dirname "$0")/.." && pwd)"
out=$1
target=$2
mkdir -p "$out"
swiftc -swift-version 6 -target "$target" -parse-as-library -O -whole-module-optimization \
    -module-name ToolLinkKit -emit-module -emit-module-path "$out/ToolLinkKit.swiftmodule" \
    -emit-library -static "$package"/Sources/ToolLinkKit/*.swift -o "$out/libToolLinkKit.a"
