# 第三方声明（THIRD-PARTY NOTICES）

本文件汇总 WPR for HarmonyOS（`com.rootrd.wpr`，下称「本项目」）随 HAP 分发或随仓库提供的全部第三方组件：版本/来源、许可证、在本项目中的位置以及本项目对其所做的修改。许可证原文位于 [`LICENSES/`](LICENSES/)，与本节一一对应。

- 本项目自有代码（ArkTS 壳、NAPI 安装器、WPR 适配层改动、宿主 `libwprhost.so`、脚本与文档）以 **MIT** 许可发布，原文见 [`LICENSES/MIT.txt`](LICENSES/MIT.txt)。
- 所有对第三方源码的修改都以补丁或独立源文件形式随仓库公开（`patches/`、`native/`、`managed/`），修改日期：2026-12。
- 本项目**不包含任何第三方游戏本体资源**；`testgame/` 为自建 XNA 冒烟游戏。用户导入的 XAP 归其各自权利人所有。

## 一览表

| # | 组件 | 版本 | 许可证 | 仓库位置 / HAP 内位置 | 是否修改 | 许可原文 |
|---|---|---|---|---|---|---|
| 1 | WPR | 上游 `8212369/WPR`（参考基线） | 见上游仓库 | `managed/Core/`（适配层结构参考） | 是（大规模重写，见下） | —（未再分发上游二进制） |
| 2 | FNA | 随 WPR 负载（`FNA.dll`） | MS-PL | `rawfile/wpr_runtime/FNA.dll`、`managed/fna-src-patched/` | 是 | `LICENSES/MS-PL.txt` |
| 3 | FNA3D | 随 WPR 源码 | zlib | `libs/arm64-v8a/libFNA3D.so`、`managed/fna-src-patched/` | 是 | `LICENSES/FNA3D.txt` |
| 4 | MojoShader | 内嵌于 FNA3D | zlib（同 FNA3D 条款） | 编译进 `libFNA3D.so` | 否 | `LICENSES/FNA3D.txt` |
| 5 | FAudio | 随 WPR 源码 | zlib | `libs/arm64-v8a/libFAudio.so` | 是（OHOS 适配） | `LICENSES/FAudio.txt` |
| 6 | SDL2 | 2.26 OHOS fork | zlib | `libs/arm64-v8a/libSDL2.so` | 是（OHOS 后端 + WPR 补丁） | `LICENSES/SDL2.txt` |
| 7 | SDL2# | 随 FNA | zlib | 编译进 `FNA.dll` | 否 | `LICENSES/SDL2-CSharp.txt` |
| 8 | Theorafile | 随 FNA | zlib | `libs/arm64-v8a/libtheorafile.so` | 否 | `LICENSES/Theorafile.txt` |
| 9 | libogg / libvorbis / libtheora | Xiph | BSD-3-Clause | 静态链接进 `libtheorafile.so`、`libwprconv.so` | 否 | `LICENSES/libogg.txt` 等 |
| 10 | Mono | 6.12 | 运行时 LGPL-2.1（部分库）/ BCL MIT | `libs/arm64-v8a/libmonosgen-2.0.so`、`rawfile/wpr_runtime/*.dll` | 是（musl/BTI/JIT 适配） | `LICENSES/Mono.txt`、`LICENSES/LGPL-2.1.txt` |
| 11 | `System.Native`（corefx） | 随 Mono | MIT | `libs/arm64-v8a/libmono-native.so` | 是（OHOS 构建） | `LICENSES/MIT.txt` |
| 12 | FFmpeg | 6.1.1 | **LGPL-2.1+** | `libs/arm64-v8a/libwprconv.so`（静态链接） | 否（仅裁剪配置） | `LICENSES/LGPL-2.1.txt` |
| 13 | zlib | 1.3.x | zlib | `libs/arm64-v8a/libz.so` | 否 | `LICENSES/zlib.txt` |
| 14 | Mono.Cecil（含 .Mdb/.Pdb/.Rocks） | 随 Mono | MIT | `rawfile/wpr_runtime/Mono.Cecil*.dll` | 否 | `LICENSES/MIT.txt` |
| 15 | Newtonsoft.Json | 随 WPR 负载 | MIT | `rawfile/wpr_runtime/Newtonsoft.Json.dll` | 否 | `LICENSES/MIT.txt` |
| 16 | ICSharpCode.SharpZipLib | 随 WPR 负载 | MIT | `rawfile/wpr_runtime/ICSharpCode.SharpZipLib.dll` | 否 | `LICENSES/MIT.txt` |
| 17 | Mono BCL / Facades | 4.5 profile | MIT（个别库见 `Mono.txt`） | `rawfile/wpr_runtime/*.dll`、`Facades/` | 否 | `LICENSES/Mono.txt` |

## 逐项说明与修改点

### 1. WPR（https://github.com/8212369/WPR）
运行器托管层基线。上游仓库未附统一 LICENSE 文件，本项目**不重新分发上游的任何二进制或完整源码副本**；`managed/Core/` 下的 WPR.* 程序集为在参考其接口的基础上重写/适配的代码，同本项目自有代码以 MIT 发布。

### 2. FNA（https://github.com/FNA-XNA/FNA，MS-PL）
随负载分发的 `FNA.dll` 及 `managed/fna-src-patched/` 源文件由本项目修改并重新编译（netstandard2.0）。修改点见 `patches/fna-ohos.patch`：

- `FNAPlatform.cs` / `SDL2_FNAPlatform.cs`：新增 `RequestOrientationChange` 方向切换接口；`TitleContainer` 在 OHOS 上做大小写不敏感查找；
- `SDL2_FNAPlatform.cs`：`PollEvents()` 收到 `SDL_APP_DIDENTERFOREGROUND` 时调用 `game.ResetElapsedTime()`，避免从后台恢复后首帧的跳变 dt；
- 工程文件改为 netstandard2.0，以适配 Mono 6.12。

### 3. FNA3D（https://github.com/FNA-XNA/FNA3D，zlib）
`libFNA3D.so` 由 FNA3D 源码交叉编译，修改点见 `patches/fna3d-ohos.patch`：

- `OPENGL_SwapBuffers` 按 XComponent surface 实际像素尺寸做 aspect-fit 呈现（letterbox/pillarbox），surface 尺寸变化时重建 faux backbuffer；
- 会话退出保护：`ForceToMainThread` 带超时等待、`FNA3D_OHOS_DrainCommands()` 排空跨线程命令、设备销毁后保留函数表/互斥量不释放并使 `AddDispose*` 直接返回，避免 Mono Finalizer 在域卸载期死锁。

### 4. MojoShader（内嵌于 FNA3D 源码树）
随 FNA3D 一起编译，未单独修改；许可为 zlib（见 `LICENSES/FNA3D.txt` 同条款）。

### 5. FAudio（https://github.com/FNA-XNA/FAudio，zlib）
`libFAudio.so` 由随 WPR 的 FAudio 源交叉编译（`native/build-fna-ohos.sh`）。OHOS 适配与 WPR 的自动暂停/音频焦点行为通过 SDL2 OHOS 后端（`OHOSAUDIO_PagePause/Resume`）协调完成。

### 6. SDL2（OHOS fork / 2.26，zlib）
`libSDL2.so` 为带 XComponent/EGL、OHAudio、手柄、触摸/键盘注入的 OHOS 后端 fork，本项目在其上追加 `patches/sdl2-ohos.patch`（35 个文件，`patch -p1` 可对 OHOS SDL2 基线重现）：

- surface 尺寸导出 `SDL_OHOS_GetSurfaceSize`、触控坐标反变换、窗口保持全屏；
- 非阻塞会话收尾协议：`nativeRequestQuit` / `nativeRunningThreads` / `nativeReleaseSession`、常驻宿主库句柄、surface/插件内存释放；
- 前后台停帧/恢复信号量、`OHOSAUDIO_PagePause/Resume` 音频焦点与系统中断协同。

### 7. SDL2#（https://github.com/FNA-XNA/SDL2-CS，zlib）
随 FNA 源码捆绑编译进 `FNA.dll`，未修改。

### 8–9. Theorafile 与 Xiph 库（zlib / BSD-3-Clause）
`libtheorafile.so` 静态链接 libogg、libvorbis、libtheora（Theorafile 的 `licenses/` 原文已复制到 `LICENSES/`）。仅用于解码游戏音频，未修改。`libwprconv.so` 中的 vorbis 编码器为 FFmpeg 自带的原生编码器（LGPL），不链接 libvorbis。

### 10. Mono 6.12（https://github.com/mono/mono）
- **运行时 `libmonosgen-2.0.so`**：按 **LGPL-2.1** 对待（Mono 运行时及部分类库为 LGPL-2.1，其余 BCL/Facades 为 MIT，完整说明见 `LICENSES/Mono.txt`）。它以**独立动态库**形式放在 HAP 的 `libs/arm64-v8a/`，与宿主 `libwprhost.so` 通过动态链接结合；本项目对运行时的修改（musl 兼容、`bti c` landing pad、`DT_GNU_HASH`/`DT_HASH`、`-z max-page-size=4096`、SONAME、OHOS 交叉构建）全部在仓库公开脚本 `native/build-mono-ohos.sh` 中，可据此重新构建替换。
  **重链接说明（LGPL-2.1 §6）**：第三方可修改 Mono 源码后运行 `native/build-mono-ohos.sh` 得到新的 `libmonosgen-2.0.so`；在解包后的 HAP 目录中替换 `lib/arm64-v8a/libmonosgen-2.0.so` 并重新签名即可（宿主仅依赖 `mono_*` 公开符号与约定的 `libmonosgen-2.0.so` SONAME）。`libwprhost.so` 的完整源码在 `native/host/`，构建脚本 `native/build-host-ohos.sh`，可按需重新链接。
- **BCL/Facades（`rawfile/wpr_runtime/*.dll`）**：MIT（个别第三方库见 `LICENSES/Mono.txt`），未修改。
- **`libmono-native.so`**：corefx `System.Native` 的 OHOS 构建，MIT。

### 11. FFmpeg 6.1.1（https://ffmpeg.org，LGPL-2.1+）
`libwprconv.so` 以**裁剪后的静态配置**链接 FFmpeg，仅用于把游戏 WMA(ASF) 音乐转成 OGG Vorbis：

- 配置：`--disable-everything --disable-programs --disable-doc --disable-network --disable-asm --disable-avdevice --disable-avfilter --disable-postproc --disable-swscale --enable-avformat --enable-avcodec --enable-avutil --enable-swresample --enable-demuxer=asf --enable-decoder=wmav1 --enable-decoder=wmav2 --enable-decoder=wmapro --enable-encoder=vorbis --enable-muxer=ogg --enable-protocol=file --enable-small`（未启用 `--enable-gpl`，无 GPL 组件，许可为 LGPL-2.1+）。
- WPR 自身与 FFmpeg 结合的唯一源文件为 `native/wpr_conv.c`（导出 `wpr_convert_wma_to_ogg`，以 MIT 发布），它通过 `dlopen("libwprconv.so")` 动态加载，可独立替换。
- **重链接脚本**：[`native/relink-ffmpeg.sh`](native/relink-ffmpeg.sh) —— 下载 FFmpeg 6.1.1 源码，设置 `FFMPEG_SRC`、`SYSROOT`、`CC` 后执行，脚本会以与随包二进制**完全相同**的 configure 参数构建静态库，并把 `wpr_conv.c` 与修改后的 FFmpeg 静态库重新链接为 `libwprconv.so`（`--exclude-libs,ALL -fvisibility=hidden` 只导出 `wpr_convert_wma_to_ogg`）。将产物放入 `hap/entry/libs/arm64-v8a/` 重新构建 HAP 即可。
- FFmpeg 源码获取：`https://ffmpeg.org/releases/ffmpeg-6.1.1.tar.xz`（或任意官方镜像）。

### 12. zlib（https://zlib.net，zlib）
`libz.so` 随 HAP 分发（被 `libwprhost.so`/`libentry.so` 使用），未修改。

### 13–16. 托管第三方程序集（MIT）
`Mono.Cecil*.dll`（IL 重定向）、`Newtonsoft.Json.dll`（JSON）、`ICSharpCode.SharpZipLib.dll`（启动器使用），均为原样分发，未修改。

## 复核方法

```bash
# 1) 查看 HAP 内原生库与托管负载
unzip -l wpr-harmony-signed.hap | grep -E "libs/arm64-v8a|rawfile/wpr_runtime" | head

# 2) 重新应用补丁（在对应上游源码树上）
patch -p1 --dry-run < patches/sdl2-ohos.patch
patch -p1 --dry-run < patches/fna-ohos.patch
patch -p1 --dry-run < patches/fna3d-ohos.patch

# 3) 重建 LGPL 组件（示例，详见各文件顶部注释）
bash native/build-mono-ohos.sh                    # libmonosgen-2.0.so
FFMPEG_SRC=... SYSROOT=... bash native/relink-ffmpeg.sh   # libwprconv.so
bash native/build-host-ohos.sh                    # libwprhost.so
```

如对许可或声明有疑问，请在仓库提交 Issue。
