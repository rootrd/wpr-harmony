# 架构说明（Architecture）

WPR for HarmonyOS 由四层组成：**ArkTS 应用壳 → NAPI 模块 `libentry.so` → 原生宿主 `libwprhost.so` → 托管运行时与原生图形/音频栈**。应用不联网、不申请系统权限，所有游戏文件与运行数据都在应用沙箱内。

## 分层总览

```mermaid
flowchart TB
  subgraph ArkTS["ArkTS 应用层（hap/entry/src/main/ets）"]
    EA["EntryAbility<br/>onCreate / onForeground / onBackground / onWindowStageCreate"]
    IDX["pages/Index.ets<br/>列表 · 导入 · 安装进度 · 游戏覆盖层 · 关于/存储/卸载弹窗"]
    RU["service/RuntimeUnpacker.ets<br/>rawfile → files/wpr/runtime 异步解包"]
    WC["common/WprCore.ets<br/>安装/启动/成就/存储/诊断/错误码映射"]
    SDLTS["service/SdlModule.ets<br/>XComponent + SDL surface · 生命周期 · 输入注入"]
    TXT["service/TextInputBridge.ets<br/>软键盘文本输入桥"]
  end

  subgraph NAPI["NAPI 模块 libentry.so（hap/entry/src/main/cpp）"]
    CORE["wpr_core.cpp<br/>parseXap / startInstall / cancelInstall /<br/>launchApp / WMA 转换 / sessionMetrics"]
    ZIP["zip_reader.cpp<br/>中央目录解析 · 安全校验 · CRC32 · 流式解压"]
  end

  subgraph Native["原生宿主与图形音频栈（hap/entry/libs/arm64-v8a）"]
    HOST["libwprhost.so<br/>wpr_launch / wpr_sdl_main<br/>Mono 嵌入 · 子 AppDomain 会话 · 日志 tee · 崩溃信号"]
    SDL2["libSDL2.so（OHOS fork + patch）<br/>XComponent/EGL · 触摸/键鼠 · OHAudio · 手柄 ·<br/>暂停/恢复信号量 · 音频焦点"]
    FNA3D["libFNA3D.so + MojoShader<br/>GLES 3.2 渲染 · aspect-fit · 退出保护"]
    FAUDIO["libFAudio.so + libtheorafile.so<br/>XAudio2 实现 · OGG 解码"]
    CONV["libwprconv.so<br/>FFmpeg 极简 WMA→OGG"]
    MONO["libmonosgen-2.0.so + libmono-native.so<br/>Mono 6.12 JIT 运行时"]
  end

  subgraph Payload["托管负载（rawfile/wpr_runtime → files/wpr/runtime）"]
    WPRDLL["WPR.*.dll / WPR.Launcher.dll / FNA.dll<br/>XNA 兼容层 · IsolatedStorage · GamerServices"]
    BCL["Mono BCL / Facades / Mono.Cecil / Newtonsoft.Json"]
    GAME["用户游戏（.xap 解包后位于 files/wpr/apps/&lt;ProductId&gt;）"]
  end

  EA --> RU
  EA --> IDX
  IDX --> WC
  IDX --> SDLTS
  SDLTS --> TXT
  WC -->|"import libentry.so"| CORE
  CORE --> ZIP
  SDLTS -->|"import libSDL2.so / dlopen"| SDL2
  SDLTS -->|"dlopen libwprhost.so"| HOST
  HOST --> MONO
  HOST --> SDL2
  HOST --> FNA3D
  HOST --> FAUDIO
  HOST --> CONV
  CORE --> CONV
  WPRDLL --> FNA3D
  WPRDLL --> FAUDIO
  WPRDLL --> SDL2
  BCL --> MONO
  GAME --> WPRDLL
```

## 启动时序（冷启动 → 进入游戏）

```mermaid
sequenceDiagram
  autonumber
  participant Sys as 系统
  participant EA as EntryAbility
  participant RU as RuntimeUnpacker
  participant IDX as Index.ets
  participant WC as WprCore → libentry.so
  participant SM as SdlModule
  participant H as libwprhost.so
  participant M as Mono

  Sys->>EA: onCreate
  EA->>EA: AppStorage: filesDir / rtUnpackState=checking / wprLifecycleState=foreground
  EA->>RU: start(context)（不阻塞）
  EA->>WC: writeBuildInfo()（写 build_info.txt 供崩溃日志用）
  EA->>Sys: onWindowStageCreate → 全屏 + 隐藏系统栏 + loadContent('pages/Index')
  par 首页渲染
    IDX->>RU: @StorageLink rtUnpackState / rtDone / rtTotal（显示「正在准备运行环境 x/287」）
  and 运行时解包（后台）
    RU->>RU: 读 files/wpr/runtime/.payload_version 与 RUNTIME_PAYLOAD_VERSION 比较
    RU->>RU: 若不一致：getRawFileContent + 异步 fs（4 路并发）→ .tmp → rename，最后原子写 .payload_version
    RU-->>IDX: rtUnpackState=ready（失败则 failed + 原因 + 重试）
  end
  RU-->>WC: countPendingWma() → 有空则后台 startWmaConvert()（3 线程，可取消）
  IDX->>WC: launch(app) → 写 launch.cfg（installDir / entryPoint / runtimeDir）
  IDX->>SM: 挂载 XComponent → 创建 EGL/SDL surface
  SM->>H: wpr_launch(launch.cfg)（经 SDL 线程/直接调用）
  H->>M: 初始化根域（仅一次）→ 在新 SDL 线程上创建子 AppDomain
  H->>H: WprRunGameOnSdlThread：补齐未转换 WMA → 运行 WPR.Launcher → 反射加载入口程序集
  H-->>IDX: runtime_status.txt: RUNNING（或 ERROR:&lt;code&gt;）
  IDX->>IDX: 轮询状态 → 显示游戏覆盖层（退出胶囊 / FPS / 音量）
```

## 导入与安装数据流

```mermaid
flowchart LR
  A["用户选择 .xap<br/>DocumentViewPicker"] --> B["WprCore.parseXap(path)"]
  B --> C["libentry: ZipReader::OpenZip<br/>中央目录 + EOCD"]
  C --> D["ValidateXapFile<br/>ZIP 结构/加密位/DRM/清单/ProductId/RuntimeType/入口程序集"]
  D -->|"失败"| E["错误码 E_* → describeError 中文提示<br/>不建目录、不写列表"]
  D -->|"成功"| F["确认弹窗：名称/版本/入口/文件数/解压后大小/覆盖提示 + 可用空间预检"]
  F --> G["startInstall(xap, destDir) 后台线程"]
  G --> H["ValidateEntries（路径/重名/大小写/条目数/总大小/压缩比）+ ExtractAll(CRC32, 可取消)"]
  H -->|"取消/失败"| I["RemoveTree(destDir) 清理半成品 → E_INSTALL_CANCELLED / E_*"]
  H -->|"成功"| J["下载归档图标 → appsDb.json 记录 → 首页列表"]
  J --> K["后台 WmaConvert（.wpr_ogg_tmp → 原子改名；失败备份 .original + 静音 OGG）"]
```

## 宿主线程模型（`libwprhost.so`）

- **Mono 根域常驻**：首次 `wpr_launch` 时初始化 Mono 并只初始化一次；宿主库句柄进程级缓存，不 `dlclose`（保证根域与回调存活）。
- **每局一个子 AppDomain**：在 SDL 线程（`SDL_CreateThread`）上 `mono_thread_attach`，创建独立子域运行 `WPR.Launcher` 与游戏入口；退出时切回根域、`mono_domain_try_unload` + GC、`mono_thread_detach_if_exiting`。崩溃/退出竞态的处理见 `A4` 条目（`FNA3D_OHOS_DrainCommands`、保留 GL 函数表与互斥量、`MonoUnhandledExceptionHook` 收尾期只 `mono_thread_exit`）。
- **stdout/stderr tee**：`StdioTeeGuard` 把游戏与 Mono 的输出重定向到管道，由独立线程写入 `files/wpr/apps/<ProductId>/game.log`（2 MB 轮转，保留 `game.log.1..3`），退出时确定性回收线程与 fd。
- **崩溃信号**：`SIGSEGV/SIGBUS/SIGABRT/SIGILL/SIGFPE/SIGTRAP` 处理器在独立信号栈上异步安全写入 `files/wpr/crash.log`（含 build_info、last_status、模块偏移 backtrace），随后恢复 `SIG_DFL` 重发原信号，不吞崩溃；`mono_install_unhandled_exception_hook` 捕获托管未处理异常。
- **会话收尾协议**：`requestSdlQuit()`（置 `quit_requested` 并唤醒暂停信号量）→ 宿主 `wpr_launch` 返回 → `sdlRunningThreads()==0` 后 `releaseSdlSession()` 释放回调/tSFN，ArkUI 不被阻塞。
- **前后台**：`notifySdlPageHide/Show` → SDL 暂停/恢复信号量（游戏线程阻塞于 `SDL_SemWait(g_ohosResumeSem)`）→ `OHOSAUDIO_PagePause/Resume` 挂起/恢复 AudioRenderer 并让出音频焦点；回前台后 FNA 在 `SDL_APP_DIDENTERFOREGROUND` 调 `ResetElapsedTime()`。

## 关键接口边界

| 边界 | 形式 | 说明 |
|---|---|---|
| ArkTS ↔ `libentry.so` | `import` NAPI 模块（`hap/entry/src/main/cpp/types/libentry/Index.d.ts`） | `parseXap`、`installXap`、`startInstall`、`cancelInstall`、`getInstallState`、`scanWma`、`checkRuntime`、`launchApp`、`startWmaConvert`、`cancelWmaConvert`、`getWmaConvertState`、`countPendingWma`、`sessionMetrics`；返回值均为 JSON 字符串 |
| ArkTS ↔ `libSDL2.so` | `import sdl from 'libSDL2.so'` + `SdlModule` | surface/插件注册、暂停·恢复·退出、键鼠/文本注入、光标设置 |
| ArkTS ↔ `libwprhost.so` | `dlopen`（`SdlModule`），仅导出 `wpr_launch` / `wpr_sdl_main` | `launch.cfg` 文件传参（installDir / entryPoint / runtimeDir）；`-fvisibility=hidden` |
| 宿主 ↔ 游戏 | `runtime_status.txt`、`notifications.jsonl`、`quit_requested` | 状态文件位于 `files/wpr/`，由 ArkTS 轮询；成就解锁写入 `notifications.jsonl` 由 ArkUI 弹 toast |
| 宿主 ↔ FFmpeg | `dlopen("libwprconv.so")` → `wpr_convert_wma_to_ogg(in, out)` | 宿主与 `libentry` 的 WMA 转换共用（`wma_convert_common.h`） |

## 沙箱目录布局（`files/`）

```
files/
  build_info.txt                 构建信息（版本/versionCode/commit/时间/设备），崩溃日志用
  wpr/
    runtime/                     托管运行时负载副本（287 文件，46 MB；.payload_version 为版本标记）
    apps/<ProductId>/            解包后的游戏目录（含 game.log、game.log.1..3、.wpr_patched 等）
    appsDb.json                  已安装应用列表（标题/版本/图标/入口/大小/上次运行）
    IsolatedStore/<ProductId>/AppFiles/   游戏隔离存档（IsolatedStorageFile/Settings）
    achievements/<ProductId>.json 成就数据（解锁状态/时间/G 分）
    IsolatedStorage/             旧版公共存档（只读，首次访问做非覆盖式迁移）
    game.log*                    宿主日志（每游戏目录内）
    crash.log / crash_last.log   最近一次崩溃 / 上一次崩溃归档
    runtime_status.txt           STARTING / RUNNING / EXITED / ERROR:<code>
    wma_convert.json             WMA 预转换进度（内存 + 原子写）
    notifications.jsonl          成就通知队列
```

## 版本与负载自动化

- `scripts/release/bump_version.py`：`versionName = x.y.z`、`versionCode = 1000000 + major*10000 + minor*100 + patch`，同步写 `hap/AppScope/app.json5` 与 `common/BuildInfo.ets`。
- `scripts/gen_payload_version.py`：对 `rawfile/wpr_runtime` 做内容哈希（路径 + 大小 + sha256）生成 `service/PayloadVersion.ets` 的 `RUNTIME_PAYLOAD_VERSION / FILES / BYTES`；`--check` 供 CI 校验。
- 发版：`scripts/release/release.sh`（校验 → 提升版本 → 单测 → release HAP → commit/tag/push → Release 草稿），步骤见 `docs/release-checklist.md`。
- CI：`.github/workflows/ci.yml`（单测、生成文件校验、补丁 `git apply` 检查、托管构建）、`release.yml`（tag 触发，草稿 Release + SHA256）。

## 相关文档

- 错误码与提示：[`error-codes.md`](error-codes.md)
- 发版清单：[`release-checklist.md`](release-checklist.md)
- 更新日志：[`CHANGELOG.md`](CHANGELOG.md)
- 排障与 FAQ：[`troubleshooting.md`](troubleshooting.md)
- 第三方许可：[`../THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md)
