# WPR for HarmonyOS（WP7/8 XNA 游戏运行器 · 鸿蒙移植）

把 [8212369/WPR](https://github.com/8212369/WPR)（Windows Phone 7/8 XNA 游戏运行器）移植到 **HarmonyOS API 26（arm64）** 的平板/手机上，以原生 Mono（JIT）+ 原生图形/音频栈直接在 ArkTS 应用内运行真实的 WP7/8 XAP 游戏。

- 目标设备：HUAWEI MatePad Air（2800×1840，Maleoon 920，GLES 3.2），包名 `com.rootrd.wpr`
- 验证游戏：**Bejeweled LIVE**（PopCap，WP7 XNA，已解密 XAP，46 MB）——导入 → 列表 → 启动 → 主菜单 → PLAY → CLASSIC → 8×8 宝石盘可实际操作
- 仓库不包含任何第三方游戏本体资源；`testgame/` 为自建 XNA 冒烟游戏（`SoundEffect` + `SpriteBatch`）

![menu](docs/screenshots/menu.jpeg)

## 下载

- **v0.1.0 签名 HAP**（约 57 MB，含内置托管运行时）：[wpr-harmony-signed.hap](https://github.com/rootrd/wpr-harmony/releases/download/v0.1.0/wpr-harmony-signed.hap)
  - SHA-256：`4153d7f63edb66517d6e308334ad6048dde6612f91ebce9626f371602fafc65c`
  - 安装：`hdc install -r wpr-harmony-signed.hap`
- Release 说明：[v0.1.0](https://github.com/rootrd/wpr-harmony/releases/tag/v0.1.0)

## 功能特性

| 能力 | 说明 |
|---|---|
| XAP 导入 | ZIP 中央目录解析 + zlib 流式解压、`WMAppManifest.xml` / `AppManifest.xaml` 解析、图标（PNG）读取缓存、WMA 音频扫描、导入/安装进度 |
| IL 兼容补丁 | 首启用 Mono.Cecil 将 `Microsoft.Xna.Framework.*` / `System.Windows` / `IsolatedStorage` / `Media` 等重定向到 WPR 兼容程序集（`.wpr_patched` 标记） |
| 运行时 | 原生 **Mono 6.12**（`prctl(0x6a6974)` 解锁 OHOS JIT，`bti c` landing pad）执行游戏 IL；`libmono-native.so` 提供 `System.Native` |
| 图形 | 自建 **SDL2 OHOS fork** + **FNA3D**（OpenGL ES 3.2 / MojoShader）：XNA `SpriteBatch`、RenderTarget、Surface、Shader |
| 全屏等比缩放 | FNA3D `SwapBuffers` 按 XComponent surface 实际像素（`SDL_OHOS_GetSurfaceSize`）做 aspect-fit letterbox/pillarbox；SDL 层把触控坐标反变换回游戏逻辑窗口 |
| 方向切换 | 宿主未提供方向回调时，WPR 调用 FNA `FNAPlatform.RequestOrientationChange(game, orientation)` 完成 SDK 等价的方向切换（翻转后缓冲尺寸 → 更新 `GameWindow.CurrentOrientation` → `Reset` → 触发 `OrientationChanged`），游戏据此切换界面横竖屏布局 |
| 音频 | **FAudio** + **theorafile**；启动前用 `libwprconv.so`（极简 FFmpeg）把游戏 WMA 音乐就地转成 OGG；切后台挂起 OHOS AudioRenderer 释放焦点，来电/系统音频中断期间不抢音，回前台才恢复 |
| 前后台生命周期 | `EntryAbility` 与页面可见性经 `AppStorage` 合并同步到 SDL：切后台停帧并暂停 FAudio、释放音频焦点；回前台恢复并调用 `game.ResetElapsedTime()` 避免首帧 dt 跳变；退出前先唤醒被暂停的游戏线程以兼容 A1 退出协议；被系统回收后重新进入不崩 |
| 沙箱 | `IsolatedStorageFile` / `IsolatedStorageFileStream` 由 `WPR.WindowsCompability` 实现；`HOME`/`XDG_*` 指向应用沙箱 `files/wpr/`；存档与成就按 `ProductId` 隔离 |
| 导入安全 | 导入确认前完成 ZIP 结构、加密位、DRM 标记、清单、RuntimeType、入口程序集校验（`E_*` 错误码 + 中文建议）；解压前拒绝路径穿越、绝对路径、非法文件名、重名/大小写冲突、条目数/总大小超限、压缩比异常（zip bomb），解压时逐条 CRC32 校验；失败或取消自动清理半成品目录 |
| 安装体验 | 确认弹窗显示标题/版本/入口/文件数/大小与**解压后所需空间**，同 ProductID 提示覆盖，空间不足预检；安装进度可**取消**；安装/卸载/启动互斥 |
| 存储与卸载 | 首页「存储」弹窗显示运行时副本、游戏、其他占用与可用空间，可「重建运行时」「清理游戏日志」；卸载前二次确认（显示将释放空间，可选「同时删除存档与成就」），运行中的游戏不可卸载 |
| 关于与诊断 | 首页「关于」弹窗显示版本/versionCode/构建 commit 与时间/运行时负载版本、更新日志、第三方许可、隐私说明；「导出诊断」经系统文件选择器打包 `runtime_status.txt`、`crash.log`、设备与构建信息、各游戏 `game.log*`、成就摘要 |
| 游戏内覆盖层 | 游戏运行中左上角「菜单」胶囊唤出半透明面板：继续游戏、音量（应用级 0–100%）、FPS 显示开关（FNA 每秒写入 `fps.txt`，右上角实时显示）、退出游戏（走退出确认）；成就 toast 与 FPS 显示位于安全区且透传触控，不拦截游戏操作 |
| 应用列表管理 | 按名称搜索（标题/发行商/作者/ProductID）、按名称或最近运行排序；卡片显示运行状态（运行中/已就绪）、占用空间、上次运行时间 |
| 成就中心 | 首页「成就」弹窗按游戏汇总已解锁/总数与 G 分，列出每个成就的名称、描述、G 分、解锁时间与状态；成就持久化在 `Database/achievements.json`，toast 排队展示；支持清除全部成就数据，卸载时可联动删除该游戏成就 |
| WP 能力适配 | `VibrateController` 振动（写入通知流 → ArkUI `@ohos.vibrator`）；`Guide.BeginShowMessageBox` / `BeginShowKeyboardInput` / `MessageBox.Show` 经文件桥接到 ArkUI 覆盖对话框（游戏线程阻塞等待响应，带超时兜底）；`StorageDeviceSelector`、社交/商店入口、`DelayNotifications` 等为显式降级（返回默认值/空操作，不抛异常）；游戏线程固定 `CultureInfo.InvariantCulture` 解析数字与日期 |
| 体验 | 游戏图标、运行状态文件（`runtime_status.txt`：`STARTING/RUNNING/EXITED/ERROR:分类提示`）、成就解锁 `notifications.jsonl` → ArkUI toast、错误分类提示、上次崩溃横幅与导出 |
| 内置运行时 | 托管运行时（WPR 适配 DLL + 裁剪后的 Mono BCL/Facades，176 个文件、约 20.8 MB）随 HAP `rawfile/wpr_runtime` 内置（`scripts/payload/prune_runtime.py` 白名单裁剪，签名 HAP 约 32 MB）；负载版本由内容哈希 + 解包布局版本自动生成（`scripts/gen_payload_version.py`），首次启动或负载变化时先清理旧副本再异步解包到 `files/wpr/runtime` |

## 目录结构

```
hap/                  HarmonyOS 工程（ArkTS + NAPI C++，API 26）
  entry/src/main/cpp/         libentry.so：XAP 解析/解压/安装（wpr_core.cpp, zip_reader.cpp）
  entry/src/main/ets/         ArkTS 壳（Index.ets 页面、WprCore.ets 桥接、SDP/SDL 适配 service/）
  entry/libs/arm64-v8a/       预编译原生库（见下）
  entry/src/main/resources/rawfile/wpr_runtime/  托管运行时负载（解包到沙箱）
  build-profile.json5         已移除签名配置（signingConfigs: []），构建前请填回自己的签名
managed/Core/            WPR 托管层适配源码（netstandard2.0：WPR.Launcher / WPR / XnaCompabilityPatch / GamerServices / …）
managed/fna-src-patched/ 修改过的 FNA 源文件（FNAPlatform.cs, SDL2_FNAPlatform.cs）
patches/fna-ohos.patch   FNA 相对上游的补丁（方向接口 + TitleContainer 大小写不敏感查找 + netstandard2.0 工程 + 前台恢复重置 elapsed time）
patches/sdl2-ohos.patch  SDL2 OHOS fork 相对基线的补丁（surface 尺寸导出、触控反变换、窗口保持全屏、会话退出与资源释放、前后台停帧/恢复与音频焦点管理）
patches/fna3d-ohos.patch FNA3D 相对上游的补丁（aspect-fit 呈现、faux backbuffer 尺寸变化重建）
native/host/             libwprhost.so 宿主（Mono 嵌入 + SDL 线程 + WMA 预转换 + stdout 日志 tee）
native/build-mono-ohos.sh     Mono 6.12 OHOS 交叉编译脚本
native/build-fna-ohos.sh      FNA3D + FAudio OHOS 交叉编译脚本
native/build-host-ohos.sh     宿主 libwprhost.so 交叉编译脚本
native/wpr_conv.c             libwprconv.so 源码（FFmpeg WMA→OGG）
native/relink-ffmpeg.sh       FFmpeg LGPL 合规重链接脚本（重建 libwprconv.so）
testgame/                自建 XNA 冒烟测试游戏源码
tests/unit/              主机单测（XAP 校验夹具 + ZIP 安全断言 + 结果比对）
scripts/                 负载版本生成（gen_payload_version.py）、负载裁剪（payload/）、发版（release/）、设备冒烟（e2e/）、性能与长稳（perf/、soak/）
docs/                    架构、错误码、排障、兼容性矩阵、性能基线、Soak 报告、CHANGELOG、发版清单、截图
.github/                 CI / Release workflows、Issue 模板、PR 模板
THIRD-PARTY-NOTICES.md   第三方组件声明（组件/版本/来源/许可/修改点）
LICENSES/                第三方许可证原文（MIT、zlib、MS-PL、BSD-3、LGPL-2.1、Mono 等）
```

文档入口：[转手文档](HANDOVER.md) · [架构说明](docs/architecture.md) · [排障指南](docs/troubleshooting.md) · [错误码](docs/error-codes.md) · [兼容性矩阵](docs/compatibility.md) · [渲染覆盖](docs/render-coverage.md) · [设备与 GPU 矩阵](docs/device-matrix.md) · [音频栈](docs/audio.md) · [输入矩阵](docs/input-matrix.md) · [性能基线](docs/performance.md) · [长稳报告](docs/soak-report.md) · [安全审计](docs/security-audit.md) · [发布签名](docs/release-signing.md) · [更新日志](docs/CHANGELOG.md) · [发版清单](docs/release-checklist.md) · [贡献指南](CONTRIBUTING.md) · [第三方声明](THIRD-PARTY-NOTICES.md)

### 原生库（`hap/entry/libs/arm64-v8a/`）

| 库 | 来源 |
|---|---|
| `libSDL2.so` | SDL 2.26 的 OHOS 后端 fork（XComponent/EGL、OHAudio、手柄、触摸/键盘注入）+ `patches/sdl2-ohos.patch` |
| `libFNA3D.so` / `libFAudio.so` | 由 WPR 的 FNA3D/FAudio/MojoShader 源交叉编译（`native/build-fna-ohos.sh` + `patches/fna3d-ohos.patch`） |
| `libmonosgen-2.0.so` | Mono 6.12 运行时（`native/build-mono-ohos.sh`，含 musl/BTI/JIT 适配） |
| `libmono-native.so` | corefx `System.Native` 的 OHOS 构建 |
| `libtheorafile.so` / `libz.so` | 音频解码 / zlib |
| `libwprconv.so` | 极简 FFmpeg 6.1.1（asf demuxer + wmav1/2/wmapro decoder + vorbis encoder + ogg muxer）静态链接 |
| `libwprhost.so` | `native/host/wpr_host.cpp` 构建（常驻 Mono 根域 + 每局独立子 AppDomain、stdout/stderr tee、链式崩溃信号处理） |
| `libentry.so` | 应用 NAPI 模块（由 HAP 构建生成） |

## 构建 HAP

前置：DevEco Studio（HarmonyOS SDK API 26，含 `hdc`/`toolchains`）、JDK 21+（本机用 JDK 25）、Node（DevEco 自带）。

1. 在 `hap/build-profile.json5` 中填入自己的签名配置（`signingConfigs`），或使用 DevEco Studio 自动签名：
   ```jsonc
   "signingConfigs": [{
     "name": "default", "type": "HarmonyOS",
     "material": { "certpath": "...", "storePassword": "...", "keyAlias": "...",
                   "keyPassword": "...", "profile": "...", "signAlg": "SHA256withECDSA", "storeFile": "..." }
   }]
   ```
2. 命令行构建：
   ```bash
   export PATH="/path/to/jdk/bin:/path/to/DevEco/tools/node:$PATH"
   cd hap
   /path/to/DevEco/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
   # 产物：hap/entry/build/default/outputs/default/entry-default-signed.hap
   ```
3. 安装到设备（需开启开发者模式与 USB 调试）：
   ```bash
   hdc install -r entry-default-signed.hap
   hdc shell aa start -a EntryAbility -b com.rootrd.wpr
   ```

### 修改托管层（`managed/`）后

托管 DLL 从 `rawfile/wpr_runtime` 解包到沙箱，**修改后必须同时**：
1. 将新 DLL 复制到 `hap/entry/src/main/resources/rawfile/wpr_runtime/`；
2. 运行 `python scripts/gen_payload_version.py` 重新生成 `hap/entry/src/main/ets/service/PayloadVersion.ets`（按内容哈希自动更新 `RUNTIME_PAYLOAD_VERSION`，不再手改；CI 用 `--check` 校验是否忘记）。

### 重新编译原生组件

- 宿主 `libwprhost.so`：`bash native/build-host-ohos.sh`（用 OHOS clang++ 编译 `native/host/wpr_host.cpp` 为静态 libc++ 的共享库，随后在 `.dynstr` 内把 `NEEDED libmonosgen-2.0.so.1` 原位改为 `libmonosgen-2.0.so`）；可通过环境变量 `OHOS_NDK` / `SYSROOT` / `CXX_INCLUDE` / `MONO_PREFIX` / `HOST_SRC` / `OUT` 指定工具链与路径，脚本顶部注释有 Linux 构建机示例。仅导出 `wpr_launch` 与 `wpr_sdl_main`（`-fvisibility=hidden`）；编译开启 `-Wall -Wextra`，当前 0 告警。入口 cpp（`hap/entry/src/main/cpp`）同样以 `-Wall -Wextra` 构建。
- FNA3D / FAudio：在 Linux 构建机准备 OHOS NDK clang sysroot 与 SDL2 OHOS 头文件/库，FNA3D 源码应用 `patches/fna3d-ohos.patch` 后运行 `native/build-fna-ohos.sh`（按实际路径修改脚本内 `ROOT/SYSROOT`）。FNA3D 补丁在 aspect-fit 全屏呈现之外还包含会话退出保护：`ForceToMainThread` 使用带超时的信号量等待并在设备销毁/退出时立即返回，`FNA3D_OHOS_DrainCommands()` 在卸载子 AppDomain 前由宿主调用以唤醒所有阻塞的跨线程命令调用而不触碰已销毁的 GL 上下文，避免 `mono_domain_try_unload` 因游戏后台加载线程卡在 `SDL_SemWait` 而死等。同时保留 `renderer`/`device`/各 dispose 锁不在退出时释放（并令 `AddDispose*` 在设备销毁后直接返回），避免 Mono `Finalizer` 线程在域卸载阶段运行迟到析构器时锁已释放互斥量导致 `mono_domain_finalize` 永久死锁；宿主退出期未处理异常钩子对后台收尾异常仅终止当前线程（`mono_thread_exit`）而不中止进程。
- Mono：`native/build-mono-ohos.sh`（Mono 6.12 源码 + syroot；注意 OHOS musl 加载器要求库同时带 `DT_GNU_HASH` 与 `DT_HASH`，链接需 `-Wl,-z,max-page-size=4096`，SONAME 需为 `libmonosgen-2.0.so` 而不是 `.so.1`）。
- FNA：在 `managed/fna-src-patched/` 的基础上应用 `patches/fna-ohos.patch`（或直接取上游 FNA 源码打补丁），`dotnet build FNA.Core.csproj -c Release`（netstandard2.0）。
- SDL2：以 OHOS SDL2 fork 源码为基线应用 `patches/sdl2-ohos.patch` 后按其 CMake 流程构建（`patch -p1 < sdl2-ohos.patch`）。补丁额外实现非阻塞 `nativeRequestQuit`/`nativeRunningThreads`/`nativeReleaseSession` 会话收尾协议、常驻宿主库句柄（避免每局 `dlclose` 使根域与回调失效）、surface/插件内存正确释放，以及前后台暂停/恢复信号量、`OHOSAUDIO_PagePause/Resume` 音频焦点挂起与系统中断协同。
- WPR 托管层：`dotnet build managed/Core/WPR.Launcher/WPR.Launcher.csproj -c Release`（netstandard2.0）。

### 运行时负载来源

`hap/entry/src/main/resources/rawfile/wpr_runtime/` 由 WPR 适配程序集（`managed/Core` 各工程输出）与 Mono 4.5 BCL/Facades 组成。若需从零生成：准备 Mono 的 netstandard/4.5 BCL 与 `Facades/`，与编译好的 WPR.*.dll 一并放入该目录。

## 测试与本地校验

`tests/unit/` 是导入校验与 ZIP 安全的主机单测：用合成的最小 XAP 夹具（无任何真实游戏数据）覆盖合法包与各类非法包（非 ZIP、空包、截断、PlayReady 封装、`WMAppPRHeader.xml`、加密标志、清单损坏、Silverlight/未知类型、缺字段、入口程序集缺失、路径穿越、绝对路径、重名与大小写冲突、zip bomb 压缩比、条目数超限、非法 UTF-8 文件名等 31 种），并由 `test_zip_safety.cpp` 直接对 `zip_reader` 做 12 项断言（打开/校验、路径安全、CRC32 读写、解压、取消、目录清理）。需要 Linux/macOS 上的 `g++`（C++17）与 zlib：

```bash
bash tests/unit/run.sh   # 生成夹具 → 编译 wpr_core.cpp/zip_reader.cpp（NDK API 用 shim 替代）→ 比对错误码 → ZIP 安全断言
python scripts/gen_payload_version.py --check     # 负载版本与 rawfile 一致
python scripts/release/bump_version.py --print    # 当前版本/versionCode
```

- 错误码定义与用户提示对照见 [`docs/error-codes.md`](docs/error-codes.md)。
- 设备端冒烟：`python scripts/e2e/smoke_device.py`（环境变量见脚本顶部与 `docs/troubleshooting.md`）。
- 性能采集与长稳：`scripts/perf/`、`scripts/soak/`，结果写入 [`docs/performance.md`](docs/performance.md)、[`docs/soak-report.md`](docs/soak-report.md)。
- CI：`.github/workflows/ci.yml` 执行上述单测、生成文件校验、补丁检查和托管构建；打 tag 触发 `release.yml`。

## 使用

- 首次启动（或运行时负载更新后）在后台异步解包 `wpr_runtime`（176 个文件，4 路并发 I/O；负载版本变化时先清空旧运行时目录再解包），首页立即可交互并显示「正在准备运行环境 x/287」进度；解包完成前「启动」按钮禁用。文件采用 `.tmp` 写入后原子改名、`.payload_version` 最后写入，中途退出或失败后下次启动自动重解；失败时首页显示具体原因并可点击「重试」。
- 音乐（WMA→OGG）在应用安装完成或空闲时于后台并发预转换（3 路并发），首页显示「正在预转换音乐 x/y」并可「取消」；单曲失败只影响该曲（备份 `.original` 后回退为静音 OGG，界面提示失败数），不会卡住游戏。启动游戏时若仍有未完成曲目，在游戏画面上方以透传触控的浮条显示转换进度（每曲加锁避免与后台任务重复转换，`.wpr_ogg_tmp` 原子改名）；全部转好后二次启动音乐转换零等待（实测点击启动到 `RUNNING` < 1 s）。

1. 安装并启动应用，首页显示运行时就绪状态与应用列表。
2. 点「导入 XAP」，选择已解密的 WP7/8 XAP（系统文件选择器）。
3. 确认解析结果（名称/版本/入口/文件数/大小），等待安装完成（列表出现图标）。
4. 点「启动」进入游戏（应用内 XComponent 全屏呈现；触控映射到游戏 480×800/800×480 逻辑窗口）。
5. 游戏运行中可点左上角半透明「退出」胶囊或按系统返回键，弹出「继续游戏 / 退出」确认框（不会直接杀进程或退出宿主）；确认退出后走正常会话收尾（子 AppDomain 卸载、SDL 资源释放）回到列表，返回列表也可再点「卸载」游戏目录（二次确认，可选同时删除存档与成就）。首页顶部「存储」可查看占用/重建运行时/清理游戏日志，「关于」可查看版本、更新日志、第三方许可与导出诊断。

## 权限与隐私

- **仅申请一项普通权限**：`ohos.permission.VIBRATE`（normal 级别，用于 `VibrateController` 的触感反馈，C7 接入；无需用户弹窗授权）。导入 XAP 使用系统文件选择器（`DocumentViewPicker`），文件访问由系统按次授权，无需媒体/存储权限；不申请网络、位置、相机、麦克风等任何其它权限。
- **不联网**：未声明 `INTERNET` 等网络权限，应用与所运行的游戏不联网；无遥测、统计、崩溃上报或广告 SDK。
- **数据只在沙箱内**：游戏安装目录位于应用沙箱 `files/wpr/apps/<productId>`，游戏文件存档与 `IsolatedStorageSettings` 按游戏 ProductId 隔离写入 `files/wpr/IsolatedStore/<ProductId>/AppFiles/`（首次访问自动从早期版本的公共 `IsolatedStorage` 目录做非覆盖式迁移；设置项每次修改即原子写穿落盘，不依赖析构时机），成就/通知/日志位于 `files/wpr`；卸载应用时删除对应沙箱数据。
- **诊断日志仅本地保存**（`game.log`、`runtime_status.txt` 等），不会自动上传；只有用户主动导出时才离开设备（路线图 E5）。
- 游戏崩溃或未处理异常会写入沙箱 `wpr/crash.log`（含信号、故障地址、模块偏移 backtrace、设备与应用版本）；下次回到首页提示上次异常，可查看或经系统文件选择器导出，不会自动上传。

## 已知限制

- 目前仅适配 XNA（非 Silverlight）游戏，需要已解密 XAP（商城 DRM 加密包无法导入）。
- 仅 arm64-v8a；GLES 3.0+ 必需（FNA3D OpenGL 驱动）。
- 屏幕为固定全屏 surface + 游戏后缓冲等比居中（不旋转物理屏幕）；游戏逻辑按横/竖屏自行绘制由方向事件驱动。
- WMA 音乐为首次启动时就地转换（数秒~20 秒），之后直接启动。
- 成就以 JSONL 通知 + toast 呈现；无在线成就/商店/联网服务。
- 手柄（GameControllerKit）、外接键鼠、多点手势需按 `docs/input-matrix.md` 的 InputProbe 清单在具备外设时逐项验收；软键盘文本输入已接通 `TextInputBridge`；振动与 `Guide` 消息框已接入（见 C7），传感器（加速度计）为固定默认值降级。
- 界面文案为中文优先（仅应用名与权限说明提供 `zh_CN`/`en_US` 资源）；**界面多语言（E6）已明确不在计划内**。

## 许可与第三方组件

本项目自有代码（ArkTS 壳、NAPI 安装器、WPR 适配层、宿主、脚本与文档）以 **MIT** 许可发布（`LICENSES/MIT.txt`）。随附或依赖的第三方组件逐项登记在 **[`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md)**（组件、版本、来源、许可、仓库/HAP 位置、修改点），许可证原文位于 **[`LICENSES/`](LICENSES/)**：

| 组件 | 许可 | 说明 |
|---|---|---|
| WPR | 见上游 [8212369/WPR](https://github.com/8212369/WPR) | 运行器托管层基线（未再分发上游二进制） |
| FNA | MS-PL | `FNA.dll`，修改见 `patches/fna-ohos.patch` |
| FNA3D / MojoShader / FAudio / Theorafile / SDL2 / zlib | zlib | 原生图形/音频库与 SDL2 OHOS fork（修改见 `patches/`） |
| Mono 6.12 | 运行时 LGPL-2.1（部分库）/ BCL MIT | `libmonosgen-2.0.so` 为独立动态库，可按 `native/build-mono-ohos.sh` 重建替换 |
| FFmpeg 6.1.1 | **LGPL-2.1+** | 仅 `libwprconv.so` 以极简配置静态链接；重链接脚本 [`native/relink-ffmpeg.sh`](native/relink-ffmpeg.sh) |
| libogg / libvorbis / libtheora | BSD-3-Clause | 静态链接进 `libtheorafile.so`（vorbis 编码使用 FFmpeg 原生编码器） |
| Mono.Cecil / Newtonsoft.Json / SharpZipLib | MIT | 托管负载程序集（原样分发） |

合规要点（完整说明见 `THIRD-PARTY-NOTICES.md`）：
- **FFmpeg（LGPL-2.1+）**：`libwprconv.so` 仅启用 `asf` demuxer、`wmav1/wmav2/wmapro` 解码、`vorbis` 编码、`ogg` 封装与 `avformat/avcodec/avutil/swresample`，未启用 GPL 组件；WPR 侧源文件仅 `native/wpr_conv.c`（通过 `dlopen` 动态加载，可独立替换）。设置 `FFMPEG_SRC`、`SYSROOT`、`CC` 后执行 `bash native/relink-ffmpeg.sh`，即可用修改后的 FFmpeg 6.1.1 以相同 configure 参数重建并重链接出新的 `libwprconv.so`。
- **Mono（LGPL-2.1 运行时）**：`libmonosgen-2.0.so` 以独立动态库随 HAP 分发，宿主通过公开 `mono_*` 符号与约定的 SONAME 动态链接；构建脚本 `native/build-mono-ohos.sh` 与宿主源码 `native/host/` 均随仓库提供，可按需重建替换后重新签名。

## 致谢

- [8212369/WPR](https://github.com/8212369/WPR)、[FNA](https://github.com/FNA-XNA/FNA)、[SDL](https://github.com/libsdl-org/SDL)、[Mono](https://github.com/mono/mono)、[FFmpeg](https://ffmpeg.org/)
- HarmonyOS SDL2 OHOS 后端及此前社区移植经验
