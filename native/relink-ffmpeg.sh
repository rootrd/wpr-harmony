#!/usr/bin/env bash
# relink-ffmpeg.sh -- LGPL-2.1+ 合规重链接脚本：重建 libwprconv.so（FFmpeg 6.1.1 极简配置 + native/wpr_conv.c）
#
# 背景：libwprconv.so 以静态方式链接了 LGPL-2.1+ 的 FFmpeg（仅 asf demuxer、wmav1/wmav2/wmapro 解码、
# vorbis 编码、ogg 封装、swresample），FFmpeg 因此成为 HAP 的一部分。依据 LGPL-2.1 第 6 条，
# 本脚本给出「以相同配置重建 FFmpeg 并与 WPR 自身目标文件重新链接」的完整可执行步骤，
# 第三方可据此替换/修改 FFmpeg 后重新生成可用的 libwprconv.so。
#
# 用法：
#   FFMPEG_SRC=/path/ffmpeg-6.1.1 SYSROOT=/path/ohos-sysroot CC=/path/llvm/bin/clang \
#     bash native/relink-ffmpeg.sh [--libs-only]
#
# 环境变量（全部可覆盖）：
#   FFMPEG_SRC    FFmpeg 6.1.1 源码目录（必需）
#   SYSROOT       OHOS arm64 sysroot（如 .../native/sysroot；必需）
#   CC            OHOS clang 交叉编译器（默认 aarch64-linux-ohos-clang）
#   AR/ NM/ RANLIB/ STRIP  对应 llvm-ar/llvm-nm/llvm-ranlib/llvm-strip（默认取 CC 同目录）
#   PREFIX        FFmpeg 静态库安装前缀（默认 $FFMPEG_SRC/build-wpr-ohos）
#   HOST_SRC      WPR 侧源文件（默认 native/wpr_conv.c）
#   OUT           输出目录（默认 ../../hap/entry/libs/arm64-v8a，即本仓库的原生库目录）
#   JOBS          并行编译任务数（默认 nproc）
#
# --libs-only 只构建/安装 FFmpeg 静态库（avformat/avcodec/avutil/swresample），不链接 libwprconv.so。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
: "${FFMPEG_SRC:?请设置 FFMPEG_SRC 指向 FFmpeg 6.1.1 源码目录}"
: "${SYSROOT:?请设置 SYSROOT 指向 OHOS arm64 sysroot}"
CC="${CC:-aarch64-linux-ohos-clang}"
CC_DIR="$(dirname "$(command -v "$CC" 2>/dev/null || echo "$CC")")"
AR="${AR:-$CC_DIR/llvm-ar}"
NM="${NM:-$CC_DIR/llvm-nm}"
RANLIB="${RANLIB:-$CC_DIR/llvm-ranlib}"
STRIP="${STRIP:-$CC_DIR/llvm-strip}"
PREFIX="${PREFIX:-$FFMPEG_SRC/build-wpr-ohos}"
HOST_SRC="${HOST_SRC:-$HERE/wpr_conv.c}"
OUT="${OUT:-$HERE/../hap/entry/libs/arm64-v8a}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
LIBS_ONLY=0
[ "${1:-}" = "--libs-only" ] && LIBS_ONLY=1

# 与随包 libwprconv.so 完全一致的 FFmpeg configure 参数。
# 只启用 WMA(ASF) -> OGG Vorbis 所需的最小集合；不使用任何 GPL 组件（--disable-gpl 为默认）。
CONFIGURE_FLAGS=(
  --prefix="$PREFIX"
  --enable-cross-compile
  --target-os=linux
  --arch=aarch64
  --cc="$CC"
  --ar="$AR"
  --nm="$NM"
  --ranlib="$RANLIB"
  --strip="$STRIP"
  --sysroot="$SYSROOT"
  --extra-cflags="-fPIC -O2"
  --extra-ldflags="-Wl,-z,max-page-size=4096"
  --disable-everything
  --disable-programs
  --disable-doc
  --disable-network
  --disable-asm
  --disable-avdevice
  --disable-avfilter
  --disable-postproc
  --disable-swscale
  --enable-avformat
  --enable-avcodec
  --enable-avutil
  --enable-swresample
  --enable-demuxer=asf
  --enable-decoder=wmav1
  --enable-decoder=wmav2
  --enable-decoder=wmapro
  --enable-encoder=vorbis
  --enable-muxer=ogg
  --enable-protocol=file
  --enable-small
)

echo "==> configure FFmpeg 6.1.1 (prefix=$PREFIX)"
cd "$FFMPEG_SRC"
./configure "${CONFIGURE_FLAGS[@]}"

echo "==> build static libs (-j$JOBS)"
make -j"$JOBS"

echo "==> install static libs to $PREFIX"
make install

if [ "$LIBS_ONLY" = "1" ]; then
  echo "==> libs-only: done ($PREFIX/lib/libavformat.a libavcodec.a libavutil.a libswresample.a)"
  exit 0
fi

echo "==> link libwprconv.so"
mkdir -p "$OUT"
# --exclude-libs,ALL + -fvisibility=hidden：只导出 wpr_convert_wma_to_ogg，不泄漏 FFmpeg 符号。
"$CC" --target=aarch64-linux-ohos --sysroot="$SYSROOT" \
  -shared -fPIC -O2 -fvisibility=hidden \
  -I"$PREFIX/include" \
  "$HOST_SRC" \
  -Wl,--exclude-libs,ALL -Wl,--gc-sections \
  -Wl,--start-group \
  -L"$PREFIX/lib" -lavformat -lavcodec -lswresample -lavutil \
  -Wl,--end-group \
  -lm -lz \
  -Wl,-soname,libwprconv.so -Wl,-z,max-page-size=4096 \
  -o "$OUT/libwprconv.so"

echo "==> done: $OUT/libwprconv.so"
ls -l "$OUT/libwprconv.so"
echo "验证导出符号：nm -D --defined-only $OUT/libwprconv.so | grep wpr_convert"
