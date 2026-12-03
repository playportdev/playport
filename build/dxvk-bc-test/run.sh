#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
TREE=$(realpath "${1:-$REPO/.work/run/vulkan-pe/dxvk}")
OUT=$(realpath -m "${2:-$REPO/.work/dxvk-bc-test}")
mkdir -p "$OUT"

flags=(-std=c++17 -O2 -g -Wall -Wextra -Werror)
if [[ ${SANITIZE:-0} == 1 ]]; then
  flags+=(-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer)
fi
"${CXX:-c++}" "${flags[@]}" -I "$TREE/src/d3d9" "$HERE/decode.cpp" -o "$OUT/decode"
"$OUT/decode"
