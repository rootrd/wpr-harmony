#!/bin/bash
# Build WPR's own FNA3D + FAudio for HarmonyOS (aarch64-linux-ohos/musl)
# against the OHOS SDL2 fork (2.26) headers/lib, on the Linux builder (ego).
set -e
ROOT="${WPR_NATIVE_ROOT:-$HOME/wpr-native}"
SYSROOT="${SYSROOT:-$HOME/ohos/sysroot}"
TRIPLE="${TRIPLE:-aarch64-linux-ohos}"
CC="${CC:-clang}"
CC="$CC --target=$TRIPLE --sysroot=$SYSROOT"
STRIP="${STRIP:-llvm-strip}"
OUT=$ROOT/out
mkdir -p $OUT $ROOT/obj

FNA_FLAGS="-O2 -fPIC -std=gnu99 -Wno-strict-aliasing -Wno-unused-function -Wno-unused-variable \
 -DFNA3D_DRIVER_OPENGL \
 -DMOJOSHADER_NO_VERSION_INCLUDE -DMOJOSHADER_USE_SDL_STDLIB -DMOJOSHADER_EFFECT_SUPPORT \
 -DMOJOSHADER_DEPTH_CLIPPING -DMOJOSHADER_FLIP_RENDERTARGET -DMOJOSHADER_XNA4_VERTEX_TEXTURES \
 -DSUPPORT_PROFILE_ARB1=0 -DSUPPORT_PROFILE_ARB1_NV=0 -DSUPPORT_PROFILE_BYTECODE=0 \
 -DSUPPORT_PROFILE_D3D=0 -DSUPPORT_PROFILE_METAL=0 -DSUPPORT_PROFILE_HLSL=0 \
 -I$ROOT/fna3d/include -I$ROOT/fna3d/src -I$ROOT/mojoshader -I$ROOT/mojoshader/profiles \
 -I$ROOT/vulkan-headers/include -I$ROOT/sdl2/include"

echo "=== FNA3D ==="
rm -f $ROOT/obj/fna_*.o
for f in \
  $ROOT/fna3d/src/FNA3D.c \
  $ROOT/fna3d/src/FNA3D_Driver_OpenGL.c \
  $ROOT/fna3d/src/FNA3D_Image.c \
  $ROOT/fna3d/src/FNA3D_PipelineCache.c \
  $ROOT/fna3d/src/FNA3D_Tracing.c \
  $ROOT/mojoshader/mojoshader.c \
  $ROOT/mojoshader/mojoshader_effects.c \
  $ROOT/mojoshader/mojoshader_common.c \
  $ROOT/mojoshader/mojoshader_d3d11.c \
  $ROOT/mojoshader/mojoshader_opengl.c \
  $ROOT/mojoshader/mojoshader_vulkan.c \
  $ROOT/mojoshader/profiles/mojoshader_profile_common.c \
  $ROOT/mojoshader/profiles/mojoshader_profile_glsl.c \
  $ROOT/mojoshader/profiles/mojoshader_profile_hlsl.c \
  $ROOT/mojoshader/profiles/mojoshader_profile_spirv.c ; do
  b=$(basename $f .c)
  $CC $FNA_FLAGS -c $f -o $ROOT/obj/fna_$b.o || { echo "FAIL $f"; exit 1; }
done
$CC -shared -fPIC -Wl,-z,max-page-size=4096 -Wl,-soname,libFNA3D.so \
  $ROOT/obj/fna_*.o -L$ROOT/lib -lSDL2 -lm -o $OUT/libFNA3D.so
$STRIP --strip-unneeded $OUT/libFNA3D.so
ls -la $OUT/libFNA3D.so
readelf -dW $OUT/libFNA3D.so | grep -E "NEEDED|SONAME|HASH"
readelf -lW $OUT/libFNA3D.so | grep -c "LOAD"

echo "=== FAudio ==="
FA_FLAGS="-O2 -fPIC -std=gnu99 -Wno-strict-aliasing -Wno-unused-function -Wno-unused-variable \
 -DFAUDIO_DISABLE_DEBUGCONFIGURATION \
 -I$ROOT/faudio/include -I$ROOT/faudio/src -I$ROOT/sdl2/include"
rm -f $ROOT/obj/fa_*.o
for f in \
  F3DAudio.c FACT3D.c FACT.c FACT_internal.c FAPOBase.c FAPOFX.c FAPOFX_echo.c FAPOFX_eq.c \
  FAPOFX_masteringlimiter.c FAPOFX_reverb.c FAudio.c FAudioFX_reverb.c FAudioFX_volumemeter.c \
  FAudio_internal.c FAudio_internal_simd.c FAudio_operationset.c FAudio_platform_sdl2.c XNA_Song.c ; do
  b=$(basename $f .c)
  $CC $FA_FLAGS -c $ROOT/faudio/src/$f -o $ROOT/obj/fa_$b.o || { echo "FAIL $f"; exit 1; }
done
$CC -shared -fPIC -Wl,-z,max-page-size=4096 -Wl,-soname,libFAudio.so \
  $ROOT/obj/fa_*.o -L$ROOT/lib -lSDL2 -lm -o $OUT/libFAudio.so
$STRIP --strip-unneeded $OUT/libFAudio.so
ls -la $OUT/libFAudio.so
readelf -dW $OUT/libFAudio.so | grep -E "NEEDED|SONAME|HASH"
readelf -lW $OUT/libFAudio.so | grep -c "LOAD"
echo DONE
