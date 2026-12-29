#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/mirror
"${CXX:-c++}" -std=c++17 -Wall -Wextra -O2 Mirror/guard.cpp -o build/mirror/mirror-guard
echo "镜像组件已编译。原生面板请依照 Linux/README.md 构建。"
