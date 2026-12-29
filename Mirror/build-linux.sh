#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/mirror
"${CXX:-c++}" -std=c++17 -Wall -Wextra -O2 Mirror/guard.cpp -o build/mirror/mirror-guard
echo "启动面板请运行 python3 Linux/mirror.py"
