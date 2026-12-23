# 错误码表（导入 / 启动）

所有错误在**导入（解析）阶段优先识别**：`parseXap` 失败时不会弹出安装确认框、不会写入应用列表，也不会创建游戏目录。ArkTS 侧统一由 `WprCore.describeError(code, fallback)` 映射成中文提示；原生侧错误码在 `hap/entry/src/main/cpp/wpr_core.cpp` 的 `ValidateXapFile` 中产生。

新增错误码时：在 `ValidateXapFile` 设置 `code`/`msg` → 在本表登记 → 在 `WprCore.describeError` 添加中文映射。

## 导入 / 解析阶段（`parseXap` / `startInstall`）

| 错误码 | 触发条件 | 用户提示 |
|---|---|---|
| `E_OPEN` | 文件打不开（被移动/删除/无权限） | 无法打开文件：文件可能已被移动、删除或没有读取权限 |
| `E_ZIP` | 不是有效 ZIP：无 EOCD、中央目录越界、空包、截断或损坏 | 不是有效的 XAP 压缩包：文件损坏、为空或未下载完整 |
| `E_ZIP_ENCRYPTED` | 中央目录条目设置了加密标志（通用位 0），即密码保护 ZIP | 压缩包条目已加密（密码保护的 ZIP），无法安装 |
| `E_DRM` | ① 文件头为 PlayReady `PRE` 容器（首个 DWORD `0x07455250`，商店加密 XAP）；② ZIP 内含 `WMAppPRHeader.xml`（商店 DRM 签名包） | 检测到 DRM / 加密的 XAP。请使用已购并解密的 XAP |
| `E_MANIFEST_UNREADABLE` | `WMAppManifest.xml` / `AppManifest.xaml` 条目无法解压或为空 | 清单文件无法读取或已损坏，请重新获取 XAP |
| `E_NO_WMAPP` | 包内没有 `WMAppManifest.xml` | 缺少 WMAppManifest.xml：这不是 WP7/8 应用包 |
| `E_NO_APPMANIFEST` | 包内没有 `AppManifest.xaml` | 缺少 AppManifest.xaml：这不是 XNA 游戏包 |
| `E_NO_PRODUCTID` | `WMAppManifest.xml` 的 `<App>` 缺少 `ProductID` | 应用清单缺少 ProductID，无法安装 |
| `E_BAD_PRODUCTID` | `ProductID` 含 `..`、`/`、`\` 或长度 > 96（防目录穿越） | 应用清单中的 ProductID 非法，无法安全安装 |
| `E_NO_TITLE` | 缺少 `Title` | 应用清单缺少 Title（应用标题），无法导入 |
| `E_NO_RUNTIME_TYPE` | 缺少 `RuntimeType` | 应用清单缺少 RuntimeType，无法判断应用类型 |
| `E_RUNTIME_SILVERLIGHT` | `RuntimeType="Silverlight"`（不区分大小写） | 这是 Silverlight 应用，不是 XNA 游戏：仅支持 RuntimeType="XNA" 的 WP7/8 游戏 |
| `E_RUNTIME_UNSUPPORTED` | 其它非 XNA 的 `RuntimeType` | 不支持该应用类型：仅支持 RuntimeType="XNA" 的游戏（附原始值） |
| `E_NO_ENTRY` | `AppManifest.xaml` 缺少 `EntryPointType` | 应用清单缺少入口点 EntryPointType |
| `E_NO_ENTRY_ASSEMBLY` | 缺少 `EntryPointAssembly` | AppManifest.xaml 缺少 EntryPointAssembly（入口程序集名） |
| `E_NO_ASSEMBLIES` | 没有任何 `<AssemblyPart>` | AppManifest.xaml 未列出任何程序集（AssemblyPart） |
| `E_ENTRY_MISSING` | `EntryPointAssembly` 未出现在 `AssemblyPart` 中，或其 `Source` 文件不在 ZIP 内 | 入口程序集缺失：（附缺失名称/文件名） |
| `E_EXTRACT` | 解包写盘失败（空间不足或 I/O 错误；含后台安装期间包变化） | 解包失败：存储空间不足或压缩包损坏 |

说明：

- 入口程序集匹配不区分大小写，比较时忽略 `.dll` 后缀；`Source` 路径在 ZIP 内按大小写不敏感查找（兼容 `./`、`\` 前缀）。
- `RuntimeType` 比较不区分大小写（`xna`/`XNA` 均可）；`ProductID` 两侧 `{}` 在解析时去除（与 WPR 一致）。
- `E_DRM` 针对的是加密/商店签名包，不会尝试解密或绕过许可；合法的已解密 XAP 不含 `WMAppPRHeader.xml`。

## 启动阶段（`launchApp` / 宿主）

| 错误码 | 触发条件 | 用户提示 |
|---|---|---|
| `RUNTIME_MISSING` | 运行时原生库或程序集缺失 | 运行时组件缺失，请重新安装应用 |
| `E_NOT_INSTALLED` | 应用列表记录存在但游戏目录不存在 | 游戏安装目录缺失，请卸载后重新导入 XAP |
| `E_ENTRY_MISSING` | 启动前检查入口 DLL 不在游戏目录 | 游戏入口程序集缺失：`<file>`；安装可能不完整 |
| `HOST_LOAD_FAILED` | `dlopen(libwprhost.so)` 失败 | 运行时宿主加载失败（附错误码） |
| `ABI_MISMATCH` | 宿主缺少 `wpr_launch` 符号 | 宿主与外壳版本不匹配 |
| `E_EXTRACT` | 安装线程解包失败 | 同导入阶段 |
| `E_OOM` | 托管 `OutOfMemoryException` 或原生内存不足（`ENOMEM` / `bad_alloc` 等） | 内存不足，游戏无法继续运行。请关闭后台应用后重试，或重启设备释放内存 |
| `E_GLES_UNSUPPORTED` | OpenGL ES / EGL 上下文或所需扩展初始化失败 | 图形初始化失败：设备 GPU 驱动不支持游戏所需的 OpenGL ES 特性或图形上下文创建失败 |
| `E_GAME_LOAD_FAILED` | 游戏程序集/依赖 DLL 加载失败（`FileNotFoundException`、`BadImageFormatException`、`Could not load` 等） | 游戏程序集加载失败（缺少依赖 DLL 或版本不匹配）：（附异常首行） |
| `E_GAME_EXCEPTION` | 游戏运行期托管异常导致退出或启动期未归类托管异常 | 游戏运行异常：（附异常首行） |
| `E_RUNTIME_INIT` | Mono 运行时 `mono_jit_init` 失败 | Mono 运行时初始化失败，请重启设备后重试，仍失败请重新安装应用 |
| `E_LAUNCHER_MISSING` | `WPR.Launcher.dll` 文件缺失或 `WPR.ApplicationLaunch.Start` 入口方法不存在 | 启动组件缺失或版本不匹配（WPR.Launcher.dll），请重新安装应用 |
| `E_LAUNCH_CFG` | `launch.cfg` 缺失或格式无效 | 缺少启动配置 / 启动配置格式无效，请返回应用重新点击启动 |
| `GAME_ERROR` | 启动时 `runtime_status.txt` 记录 `ERROR:<消息>`（旧格式无错误码前缀时兜底） | 显示宿主持久化的具体错误 |
| `E_DRM` / `E_ZIP*` 等 | 同导入阶段（后台安装线程直接回传） | 同导入阶段 |

## 崩溃日志（`wpr/crash.log`）

- 宿主在游戏 SDL 线程启动时安装信号处理器（独立信号栈 `sigaltstack`）：捕获 `SIGSEGV`、`SIGBUS`、`SIGABRT`、`SIGILL`、`SIGFPE`、`SIGTRAP`，以异步信号安全方式追加写入 `wpr/crash.log`，包含时间、信号与 `si_code`、故障地址 `si_addr`、线程/寄存器（pc/lr/sp/fp）、最后 `runtime_status.txt`、构建信息（`build_info.txt`：版本/设备/系统/ABI）与 backtrace（模块名+偏移，可用 `llvm-addr2line -e libwprhost.so <offset>` 符号化）。
- 处理器完成写盘后会恢复 `SIG_DFL` 并重新发送原信号，**不吞崩溃**：系统 tombstone 与崩溃统计照常生成。
- 同时安装 `mono_install_unhandled_exception_hook`（未处理托管异常的类型/消息/堆栈）与启动期异常捕获；每次启动游戏前 ArkTS 清除旧的 `crash.log`。
- 下次回到首页时消费一次 `crash.log`（改名归档为 `crash_last.log`），顶部显示「上次运行异常崩溃/退出」横幅，支持「查看」完整日志与「导出」（系统文件选择器保存为 `.log`，无需存储权限）。

## 分辨率 / 图形诊断（非错误码）

- 运行时状态面板的 `jitAvailable` 为当前进程内 `mmap(PROT_EXEC)` + 执行 `bti c` 探针结果（每进程只探测一次并缓存），不是安装前置校验。
