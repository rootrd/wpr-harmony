#!/usr/bin/env bash
# M1: Cross-build Mono 6.12 runtime (libmonosgen-2.0.so) for HarmonyOS API 26 arm64.
# Run on a Linux host (or MSYS2) with OHOS NDK installed.
# Produces: ./mono-ohos/lib/libmonosgen-2.0.so + include/mono-2.0 headers

set -euo pipefail

OHOS_NDK="${OHOS_NDK:-/opt/harmonyos/26.0.0/native}"
MONO_SRC="${MONO_SRC:-$(cd "$(dirname "$0")" && pwd)/mono}"
PREFIX="$(cd "$(dirname "$0")" && pwd)/mono-ohos"
BUILD="$(cd "$(dirname "$0")" && pwd)/mono-build"

export CC="$OHOS_NDK/llvm/bin/clang"
export CXX="$OHOS_NDK/llvm/bin/clang++"
export AR="$OHOS_NDK/llvm/bin/llvm-ar"
export RANLIB="$OHOS_NDK/llvm/bin/llvm-ranlib"
export STRIP="$OHOS_NDK/llvm/bin/llvm-strip"
export SYSROOT="$OHOS_NDK/sysroot"
export CFLAGS="--target=aarch64-linux-ohos --sysroot=$SYSROOT -O2 -fPIC -D__OHOS__"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="--target=aarch64-linux-ohos --sysroot=$SYSROOT"

cd "$MONO_SRC"
# Mono 6.12 master needs autogen.sh (autoconf/automake/libtool on host).
if [ ! -f configure ]; then
  ./autogen.sh --disable-visual-studio
fi

mkdir -p "$BUILD"
cd "$BUILD"
"$MONO_SRC/configure" \
  --host=aarch64-linux-ohos \
  --build=x86_64-linux-gnu \
  --prefix="$PREFIX" \
  --enable-shared=yes \
  --enable-static=no \
  --disable-monod \
  --disable-boehm \
  --with-sgen=yes \
  --disable-iconv \
  --disable-largefile \
  --disable-nls \
  --disable-debug \
  --without-x \
  --with-tls=__thread \
  ac_cv_func_mmap_fixed_mapped=yes

# Notes for musl / OHOS adaptation (apply patches to mono/ before configure if needed):
#  1. eglib: ensure epoll/pthread/signal wrappers build against musl.
#  2. io-layer: replace Linux-only /proc assumptions and termios/ioctl macros.
#  3. JIT: prctl(0x6a6974,0,0,0,0) before mmap(PROT_EXEC); emit `bti c` landing pads
#     for ARM64 BTI-enabled processes (mono_arch_emit_prolog / code chunk start).
#  4. dlopen: OHOS namespace restrictions -> use RTLD_LOCAL and absolute paths
#     under filesDir/wpr/runtime/.
#  5. libffi / GC: sgen is selected; verify stack scanning under musl pthread TLS.

make -j"$(nproc)"
make install

echo "Mono OHOS runtime installed at $PREFIX"
