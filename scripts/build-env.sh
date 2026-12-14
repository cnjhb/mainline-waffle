#!/usr/bin/env bash
# 用法: source scripts/build-env.sh
# 之后直接: make O=out ARCH=arm64 LLVM=1 -j8 Image
#
# ccache 用 masquerade 模式接入：PATH 里放一个名为 clang 的符号链接指向
# ccache，Kbuild 记录的命令行仍然是 `clang`。这样开启/关闭 ccache 不会改变
# 命令行，也就不会触发全量重编（`CC="ccache clang"` 会）。
# 见 toolchain/ccache/bin/。

_env_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
_root="$(cd "$_env_dir/.." && pwd)"

export TC="${TC:-/home/joseph/droidspaces-kernel/work/clang-prebuilts/clang-r596125/bin}"
export CCACHE_BIN="$_root/toolchain/ccache/bin"
export PATH="$CCACHE_BIN:$TC:$PATH"
export LD_LIBRARY_PATH="$TC/../lib:${LD_LIBRARY_PATH:-}"

# 让 LLVM=1 使用默认的 `clang`（即上面的 ccache masquerade）
unset CC HOSTCC HOSTCXX

export CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ccache}"
export CCACHE_MAXSIZE=20G
export CCACHE_COMPILERCHECK=content
export CCACHE_SLOPPINESS=time_macros,include_file_mtime,include_file_ctime
# 让不同构建目录尽量命中同一份缓存
export CCACHE_BASEDIR="$_root"
export CCACHE_NOHASHDIR=true

echo "[build-env] clang: $($TC/clang --version | head -1)"
echo "[build-env] ccache: $(ccache --version | head -1)"
echo "[build-env] cache:  $(ccache -s | awk '/Cache size/ {print $3, $4}')"
