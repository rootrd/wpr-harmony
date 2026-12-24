# 排障指南（Troubleshooting & FAQ）

按现象索引。日志位置：应用沙箱 `files/wpr/`（首页「关于 → 导出诊断」可一键打包 `runtime_status.txt`、`crash.log`、各游戏 `game.log*`、成就与构建信息）。

## 构建

### `hvigorw: command not found` / 构建失败提示找不到 JDK
- 需要 JDK 21+（本机验证 JDK 25）与 DevEco Studio 自带 Node：
  ```bash
  export JAVA_HOME="/path/to/jdk"
  export PATH="$JAVA_HOME/bin:/path/to/DevEco Studio/tools/node/bin:$PATH"
  /path/to/DevEco Studio/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
  ```
- 仓库的 `hap/build-profile.json5` 将 `signingConfigs` 置空，直接构建会产出**未签名** HAP，`hdc install` 会报签名/Profile 错误。请填入自己的签名配置（见 README「构建 HAP」），或使用 DevEco Studio 自动签名。**不要把签名材料提交进仓库。**
- 构建机若在 Windows 上通过 Git Bash 调用 `hdc`，路径需转换为 Windows 形式（`cygpath -w`），否则 `hdc install` 找不到文件。

### 托管 DLL 改了但设备上没生效
`rawfile/wpr_runtime` 只在 `RUNTIME_PAYLOAD_VERSION` 变化时才重新解包。运行 `python scripts/gen_payload_version.py` 重新生成 `PayloadVersion.ets`（CI 用 `--check` 校验是否忘了运行），再重新打包安装。

### `patch -p1 < patches/*.patch` 失败（`different line endings` / hunk FAILED）
补丁以 LF 行尾生成，基线源码也必须统一为 LF 且无 CRLF 混用。Windows 上先 `git config core.autocrlf false` 或对拷贝的源码树做 `\r\n → \n` 归一化；使用 `patch -p1 --dry-run` 先验证再实际打补丁。

### CI 中 `dotnet build` 还原 NuGet 失败
托管工程目标为 `netstandard2.0`。若本机/CI 配置了不可达的私有 NuGet 源，可用 `-p:RestoreSources=https://api.nuget.org/v3/index.json` 强制走官方源。

## 安装与启动

### 导入时提示「包格式不受支持 / 该 XAP 受 DRM 保护 / 需要 Silverlight」等
见 [`error-codes.md`](error-codes.md)。常见原因：
- **`E_DRM` / `E_ZIP_ENCRYPTED`**：商店下载的加密 XAP（PlayReady `PRE` 头或 `WMAppPRHeader.xml`、ZIP 条目加密位），本项目不提供解密，请使用已购/已解密的包。
- **`E_ZIP_UNSAFE`**：包内含路径穿越（`..`）、绝对路径、非法文件名（非法 UTF-8 或控制字符）、重名/大小写冲突、条目数或总解压大小超限、压缩比异常（zip bomb）、CRC 校验失败等，出于安全直接拒绝。
- **`E_RUNTIME_SILVERLIGHT`**：Silverlight 游戏不在支持范围（非目标）。
- **`E_NO_ENTRY` / `E_ENTRY_MISSING`**：入口程序集缺失或清单未声明入口。

### 安装中提示空间不足
导入确认前会预检「解压后大小 + 8 MB」与沙箱所在分区可用空间；不足时请清理存储（首页「存储 → 清理游戏日志 / 重建运行时 / 卸载不玩的游戏」）后重试。

### 启动后停在「正在准备运行环境 x/287」
首次启动或负载版本更新后会在后台解包约 46 MB / 287 个文件（通常 < 1 秒，低端闪存数秒）。若失败，首页会显示具体文件与原因，可点「重试」；也可在「存储」弹窗里「重建运行时」。常见原因：可用空间不足、解包过程被强杀（下次自动重解）。

### 启动后黑屏 / 立刻回到列表
1. 首页若出现「上次运行异常崩溃」横幅：点查看 `crash.log`，或「关于 → 导出诊断」。
2. `runtime_status.txt` 为 `ERROR:<code>` 时，界面顶部会显示对应中文建议，错误码含义见 [`error-codes.md`](error-codes.md)。
3. `E_GLES_UNSUPPORTED`：设备 GPU 不支持 GLES 3.2 / 上下文创建失败（FNA3D OpenGL 驱动要求 GLES 3.0+，推荐 3.2）。
4. 若是首次进入某游戏时黑屏较久：可能正在把 WMA 音乐转换成 OGG（画面上方会显示「正在转换剩余音乐 x/y」进度浮条）。

### 日志里没有 INFO 输出
release 构建默认抑制 INFO 级日志以减少开销；排查问题请使用 debug 构建或查看 `crash.log` / 导出诊断包。

## 运行中

### 切后台再回来画面不动 / 首帧时间跳变
- 切后台会暂停 SDL 渲染与 FAudio 并释放音频焦点（`EntryAbility.onBackground` → `notifySdlPageHide`），回前台恢复并在 `SDL_APP_DIDENTERFOREGROUND` 重置 elapsed time。若设备在后台直接回收了应用，回到前台是重新进入首页/重进游戏，属正常行为。
- 若退出后重进一直「收尾中」：确认使用的是最新构建（A1/A4 会话协议）；收集 `game.log` 与 `crash.log` 反馈。

### 游戏没声音
- 该曲 WMA 转换失败时会回退为静音 OGG（同目录保留 `*.original` 备份），界面会提示失败曲目数；`game.log` 中可见转换失败原因。
- 系统静音/音量、蓝牙音频路由也会影响；确认非后台状态（后台不抢音）。

### 手柄 / 软键盘 / 鼠标无响应
- 手柄依赖 SDL OHOS 的 GameControllerKit 绑定，键盘与文本输入走 `SdlModule.notifySdlKeyDown/notifySdlTextInput`（`TextInputBridge` 拉起系统软键盘）。若某项未生效，请附设备型号与输入方式反馈（见输入覆盖矩阵）。

### 卸载后存档还在吗？
在卸载确认弹窗中勾选「同时删除存档与成就」才会删除 `IsolatedStore/<ProductId>` 与 `achievements/<ProductId>.json`；不勾选则保留，便于重装后继续。

## 测试与 CI

### 本地跑单测
需要 `g++`（C++17）与 zlib（Linux/macOS；Windows 用 WSL 或 Git Bash + mingw）：
```bash
bash tests/unit/run.sh     # 生成 XAP 夹具 → 编译 wpr_core/zip_reader（shim 替代 NDK API）→ 校验结果并运行 ZIP 安全断言
```
Windows 上若没有可用的 `g++`，可在构建机（如 Linux）上运行；CI（`.github/workflows/ci.yml`）同样会执行。

### 设备冒烟脚本
```bash
hdc list targets                  # 确认设备在线
HDC="$(command -v hdc)" python scripts/e2e/smoke_device.py
# 可选环境变量：WPR_BUNDLE / WPR_ABILITY（默认 com.rootrd.wpr / EntryAbility）、
# HDC（hdc 可执行文件路径）、WPR_BG_BUNDLE / WPR_BG_ABILITY（用于切后台的系统应用）
```
脚本会强制停止应用、启动、点击已启用游戏的「启动」、等待 `RUNNING`、切到系统应用再回前台并断言 `RUNNING` 且无 `crash.log`，最后清理瞬态状态。UI 控件坐标按 2800×1840 平板标定，其他分辨率需按 `smoke_device.py` 顶部常量调整。

### 发版相关
见 [`release-checklist.md`](release-checklist.md)。常见错误：tag 与 `app.json5` 版本不一致（release workflow 会校验失败）；忘记运行 `gen_payload_version.py`（CI `--check` 失败）；`BuildInfo.ets` 未随版本提升（`bump_version.py` 自动生成）。

## 收集信息反馈 Issue
请提供：设备型号与系统版本、应用版本（关于页）、复现步骤、`导出诊断` zip（或 `runtime_status.txt` + `crash.log` + 相关 `game.log`）、是否为 debug/release 构建。
