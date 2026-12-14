#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
PARENT="$(cd "$ROOT/.." && pwd)"
KDIR="${KDIR:-$PARENT/waffle-kernel}"
source "$HERE/build-env.sh"
cd "$KDIR"
TARGET="${1:-Image}"
echo "[build] $KDIR -> $TARGET (-j$(nproc))"
exec make O=out ARCH=arm64 LLVM=1 CC="${CC:-ccache clang}" HOSTCC="${HOSTCC:-ccache clang}" -j"$(nproc)" "$TARGET"
