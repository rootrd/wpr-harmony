#!/usr/bin/env bash
# Build libwprhost.so (WPR HarmonyOS runtime host) for HarmonyOS API 26 arm64.
#
# Inputs (override via environment; nothing is tied to one machine):
#   OHOS_NDK     OHOS Native SDK root (default: /opt/harmonyos/26.0.0/native)
#   SYSROOT      OHOS sysroot        (default: $OHOS_NDK/sysroot)
#   CXX          clang++ binary      (default: $OHOS_NDK/llvm/bin/clang++, else clang++)
#   CXX_INCLUDE  libc++ headers dir  (default: $SYSROOT/usr/include/c++/v1; on the
#                Linux builder libc++ lives outside sysroot, e.g. $HOME/ohos/cxx/c++/v1)
#   MONO_PREFIX  OHOS Mono install prefix with include/mono-2.0 + lib/libmonosgen-2.0.so
#   HOST_SRC     wpr_host.cpp path   (default: <this dir>/host/wpr_host.cpp)
#   OUT          output directory    (default: <this dir>/out)
#
# On the Linux builder used for v0.1.0:
#   SYSROOT=$HOME/ohos/sysroot CXX_INCLUDE=$HOME/ohos/cxx/c++/v1 \
#   MONO_PREFIX=$HOME/wpr-runtime/mono-ohos HOST_SRC=$HOME/wpr-runtime/host/wpr_host.cpp \
#   OUT=$HOME/wpr-runtime/out bash native/build-host-ohos.sh
#   bash native/build-host-ohos.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OHOS_NDK="${OHOS_NDK:-/opt/harmonyos/26.0.0/native}"
SYSROOT="${SYSROOT:-$OHOS_NDK/sysroot}"
if [ -z "${MONO_PREFIX:-}" ]; then
  for d in "$HERE/mono-ohos" "$HERE/../mono-ohos"; do
    if [ -d "$d" ]; then MONO_PREFIX="$d"; break; fi
  done
  MONO_PREFIX="${MONO_PREFIX:-$HERE/../mono-ohos}"
fi
HOST_SRC="${HOST_SRC:-$HERE/host/wpr_host.cpp}"
OUT="${OUT:-$HERE/out}"
TARGET="${TARGET:-aarch64-linux-ohos}"

if [ -z "${CXX:-}" ]; then
  if [ -x "$OHOS_NDK/llvm/bin/clang++" ]; then CXX="$OHOS_NDK/llvm/bin/clang++"; else CXX=clang++; fi
fi
if [ -z "${CXX_INCLUDE:-}" ]; then
  for d in "$SYSROOT/usr/include/c++/v1" "$SYSROOT/usr/include/aarch64-linux-ohos/c++/v1"; do
    if [ -d "$d" ]; then CXX_INCLUDE="$d"; break; fi
  done
fi
STRIP="${STRIP:-$(dirname "$CXX")/llvm-strip}"
command -v "$STRIP" >/dev/null 2>&1 || STRIP=llvm-strip

[ -f "$HOST_SRC" ] || { echo "missing HOST_SRC: $HOST_SRC" >&2; exit 1; }
[ -f "$MONO_PREFIX/include/mono-2.0/mono/jit/jit.h" ] || { echo "missing Mono headers under $MONO_PREFIX" >&2; exit 1; }
mkdir -p "$OUT"

CXX_INC_FLAGS=()
if [ -n "${CXX_INCLUDE:-}" ]; then
  CXX_INC_FLAGS=(-isystem "$CXX_INCLUDE")
fi
"$CXX" --target="$TARGET" --sysroot="$SYSROOT" -fuse-ld=lld -stdlib=libc++ -static-libstdc++ \
  "${CXX_INC_FLAGS[@]}" -O2 -fPIC -fvisibility=hidden -Wall -Wextra -shared \
  -I"$MONO_PREFIX/include/mono-2.0" "$HOST_SRC" \
  -L"$SYSROOT/usr/lib/$TARGET" -L"$MONO_PREFIX/lib" -Wl,-rpath-link,"$MONO_PREFIX/lib" \
  -lmonosgen-2.0 -lhilog_ndk.z -ldl \
  -Wl,-soname,libwprhost.so -Wl,-z,max-page-size=4096 \
  -o "$OUT/libwprhost.so"

# OHOS ldso resolves NEEDED by exact file name and Mono's installed SONAME is
# libmonosgen-2.0.so.1 while the runtime ships libmonosgen-2.0.so. Shorten the
# NEEDED string in place (same byte length, NUL-padded) inside .dynstr.
python3 - "$OUT/libwprhost.so" <<'PY'
import struct, sys
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
assert b[:4] == b'\x7fELF' and b[4] == 2, 'ELF64 only'
e_shoff = struct.unpack_from('<Q', b, 0x28)[0]
e_shentsize, e_shnum, e_shstrndx = struct.unpack_from('<HHH', b, 0x3a)

def section(i):
    return struct.unpack_from('<IIQQQQIIQQ', b, e_shoff + i * e_shentsize)

shstr = section(e_shstrndx)
shstr_off = shstr[4]

def name_at(off):
    end = b.index(b'\0', shstr_off + off)
    return bytes(b[shstr_off + off:end]).decode()

old = b'libmonosgen-2.0.so.1\0'
new = b'libmonosgen-2.0.so\0\0\0'
assert len(old) == len(new)
for i in range(e_shnum):
    s = section(i)
    if name_at(s[0]) == '.dynstr':
        off, size = s[4], s[5]
        seg = bytes(b[off:off + size])
        assert seg.count(old) == 1, 'unexpected NEEDED count'
        b[off:off + size] = seg.replace(old, new)
        break
else:
    raise SystemExit('.dynstr not found')
open(p, 'wb').write(b)
print('patched NEEDED -> libmonosgen-2.0.so')
PY

"$STRIP" --strip-unneeded "$OUT/libwprhost.so"
ls -l "$OUT/libwprhost.so"
if command -v readelf >/dev/null 2>&1; then
  readelf -dW "$OUT/libwprhost.so" | grep -E 'NEEDED|SONAME'
  echo "wpr exports:"
  readelf --dyn-syms -W "$OUT/libwprhost.so" | grep -E ' wpr_' || true
fi
echo "built $OUT/libwprhost.so"
