# 贡献指南（Contributing）

欢迎提交 Issue 与 Pull Request。本项目将 Windows Phone 7/8 XNA 运行器移植到 HarmonyOS，涉及 ArkTS、NAPI C++、Mono 托管层与若干原生库补丁，改动时请遵循下面的约定。

## 开发环境

| 用途 | 需要 |
|---|---|
| 构建 HAP | DevEco Studio（HarmonyOS SDK API 26，含 `hvigorw`/`hdc`）+ JDK 21+ + Node（DevEco 自带） |
| C++ 单测 | Linux/macOS + `g++`（C++17）+ zlib（Windows 可在 WSL 或构建机运行） |
| 托管层 | .NET SDK 8（`dotnet build`，目标 `netstandard2.0`） |
| 原生库重编（可选） | OHOS NDK clang 交叉工具链 + Linux 构建机（脚本见 `native/`） |

快速开始：

```bash
# 1) HAP 构建（先在 hap/build-profile.json5 填入自己的 signingConfigs）
export JAVA_HOME=/path/to/jdk
export PATH="$JAVA_HOME/bin:/path/to/DevEco/tools/node/bin:$PATH"
cd hap && /path/to/DevEco/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon

# 2) 单元测试（XAP 校验 31 夹具 + ZIP 安全 12 项断言）
bash tests/unit/run.sh

# 3) 生成文件一致性校验（CI 同款）
python scripts/gen_payload_version.py --check
python scripts/release/bump_version.py --print
```

更多架构与接口说明见 [`docs/architecture.md`](docs/architecture.md)，排障见 [`docs/troubleshooting.md`](docs/troubleshooting.md)。

## 目录约定

- `hap/`：HarmonyOS 工程。ArkTS 在 `entry/src/main/ets/`，NAPI C++ 在 `entry/src/main/cpp/`，预编译原生库在 `entry/libs/arm64-v8a/`，托管负载在 `entry/src/main/resources/rawfile/wpr_runtime/`。
- `managed/Core/`：WPR 适配层源码（`dotnet build managed/Core/WPR.Launcher/WPR.Launcher.csproj -c Release`）。
- `managed/fna-src-patched/`：修改过的 FNA 源文件；**不要**只改这里而不更新 `patches/fna-ohos.patch`。
- `patches/`：对上游的补丁（`sdl2-ohos.patch`、`fna-ohos.patch`、`fna3d-ohos.patch`），必须保持 `patch -p1 --dry-run` 可对基线通过。
- `native/`：宿主与各库的构建脚本、`wpr_conv.c`、`relink-ffmpeg.sh`。
- `tests/unit/`：主机单测与 XAP 夹具生成器（夹具全部为合成数据，**禁止**提交真实游戏文件）。
- `scripts/`：负载版本生成、发版、设备冒烟、性能/长稳采集。
- `docs/`：架构、错误码、排障、兼容性、性能、Soak 报告、CHANGELOG、发版清单。
- `THIRD-PARTY-NOTICES.md` + `LICENSES/`：第三方声明与许可原文。

## 提交规范

- 提交信息用 `type(scope): subject`：`feat` / `fix` / `docs` / `test` / `chore` / `refactor`，scope 用目标清单编号或模块（如 `A2`、`F2`、`release`）。
- 一次提交只做一件事；涉及界面、协议或行为变化时同步更新 `docs/CHANGELOG.md` 与相应文档。
- **禁止提交**：签名证书/Profile/密码、真实游戏 XAP、设备抓取的个人数据、`build/`、`.hvigor/`、`oh_modules/` 等产物。
- 改动托管层（`managed/` 或 `rawfile/wpr_runtime/*.dll`）后必须运行 `python scripts/gen_payload_version.py` 并一并提交生成的 `service/PayloadVersion.ets`，否则设备端不会重新解包（CI 的 `--check` 会拦截）。
- 版本号只通过 `python scripts/release/bump_version.py x.y.z` 修改（同时更新 `app.json5` 与 `BuildInfo.ets`），不要手改单个文件。

## 修改补丁文件

1. 在基线源码树上应用现有补丁，做修改；
2. 以 **LF** 行尾、`diff -u` 统一格式重新生成补丁（注意 `\ No newline at end of file`），放到 `patches/`；
3. 用干净的基线树验证：`patch -p1 --dry-run < patches/xxx.patch`，并确认打补丁后的源码树与开发树逐字节一致；
4. 在 PR 描述中写明补丁对应上游版本/基线来源。

## 测试要求

- C++/ZIP/清单校验逻辑：在 `tests/unit/` 增加夹具或断言，`bash tests/unit/run.sh` 全绿。
- 影响启动、安装、卸载、前后台、退出协议等真机行为的改动：请附设备型号/系统版本、`release` 或 `debug` 构建、操作步骤，以及 `导出诊断` 的结果摘要（无 `crash.log`）。
- 发版相关改动：跑 `bash scripts/release/release.sh` 的干跑流程或按 `docs/release-checklist.md` 验证。
- 涉及新错误码：同步更新 `docs/error-codes.md` 与 `WprCore.describeError`。

## 第三方与许可

- 新增第三方组件必须在 `THIRD-PARTY-NOTICES.md` 登记（版本、来源、许可、修改点），并把许可原文放入 `LICENSES/`。
- 不得引入 GPL/AGPL 或其他与 LGPL-2.1+ 重链接义务冲突的组件；改动 FFmpeg 配置时同步更新 `native/relink-ffmpeg.sh` 与 README。
- 不得提交任何游戏本体或解密工具。

## 行为准则

保持讨论就事论事、尊重他人；不接受任何形式的游戏盗版、DRM 绕过或侵犯第三方权利的内容。
