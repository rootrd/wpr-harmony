# 更新日志 / Changelog

本项目遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)；版本号记录在 `hap/AppScope/app.json5`（`versionName` / `versionCode`），由 `scripts/release/bump_version.py` 维护。`versionCode = 1000000 + major*10000 + minor*100 + patch`。

## [0.2.0] - 2026-12-24

第 1 批「稳定可日常使用」：P0 9 项全部完成 + 发版门禁。

### 新增与改进

- **A2 前后台生命周期**：切后台自动停帧、挂起 OHOS AudioRenderer 释放音频焦点；回前台恢复并调用 `game.ResetElapsedTime()` 避免首帧 dt 跳变；退出前先唤醒被暂停的游戏线程，保持 A1 退出协议与音频预关闭顺序；被系统回收后重新进入不崩溃。
- **A1 游戏内退出与按游戏隔离存档**：左上角退出胶囊、系统返回键确认框（继续游戏 / 退出）；`IsolatedStorage` 按 `ProductId` 隔离到 `IsolatedStore/<ProductId>/AppFiles/`，`IsolatedStorageSettings` 原子写穿。
- **A4 会话收尾与重复启动**：非阻塞退出协议、根域常驻 + 每局独立子 AppDomain、每局资源与光标 PixelMap 回收；运行中禁止重复启动/卸载。
- **A5 崩溃收集**：native 致命信号与 Mono 未处理异常落盘 `crash.log`（含构建/设备信息、可符号化回溯），下次启动横幅提示、查看与导出。
- **B1/B4**：运行时负载异步解包（进度、失败重试、原子版本戳）；WMA 后台并发预转换（可取消、单曲失败静音兜底、启动进度浮条）。
- **C2 错误码体系**：导入阶段完整校验（ZIP/加密/DRM/清单/RuntimeType/入口程序集）并给出中文原因与建议。
- **B2**：运行时负载版本改为按 `rawfile/wpr_runtime` 内容哈希自动生成（`PayloadVersion.ets`），无需手工修改。
- **E1**：新增「关于」页：版本/versionCode/构建提交与时间/负载版本/更新日志/第三方许可摘要，提供「导出诊断」入口。
- **E5**：`game.log` 按 2 MB 轮转保留 3 份；设置/关于提供诊断包导出（summary + 构建信息 + 日志 + 崩溃记录 + 各游戏状态）。
- **B6**：卸载二次确认（显示释放空间，可选同时删除存档与成就）；运行中不可卸载。
- **G6**：统一 SemVer 版本管理（`app.json5` / `BuildInfo.ets` / tag / Release 一致）、`CHANGELOG.md`、发版脚本 `scripts/release/release.sh` 与清单。
- **G3**：主机单测扩展至 31 个 XAP 校验夹具 + 12 项 ZIP 安全断言；新增设备端冒烟脚本 `scripts/e2e/smoke_device.py`。
- **G2**：GitHub Actions CI（单测、生成文件一致性、补丁格式、治理文档与许可文件、FNA 补丁校验、托管层构建）与 tag 发布草稿工作流。
- **C3/F2 导入安全**：ZIP 条目校验（路径穿越、绝对路径、非法 UTF-8/控制字符、重名与大小写冲突、条目数/单条目/总大小上限、压缩比 zip bomb）、逐条目 CRC32 校验、`E_ZIP_UNSAFE` 中文提示；失败/取消自动清理半成品目录。
- **B5/B3 安装与存储**：安装中可取消；确认弹窗显示解压后大小与覆盖提示；可用空间预检；「存储」弹窗显示运行时/游戏/日志/可用空间并可重建运行时、清理日志。
- **E4 游戏内覆盖层**：左上角「菜单」面板（继续游戏、音量 0–100%、FPS 显示开关、退出游戏）；FNA 每秒写入 `fps.txt` 供实时 FPS 显示；成就 toast 与 FPS 显示避让安全区并透传触控。
- **E3 应用列表管理**：搜索（名称/发行商/作者/ProductID）、按名称或最近运行排序、卡片显示运行状态/占用空间/上次运行时间。
- **C8 成就中心**：按游戏汇总与逐项成就列表（名称/描述/G 分/解锁时间/状态）、持久化读写 `Database/achievements.json`、清除全部成就、卸载联动删除该游戏成就。
- **C7 WP 能力**：`VibrateController` 振动（通知流 → `@ohos.vibrator`，声明 `ohos.permission.VIBRATE`）；`Guide` 消息框/输入框与 `MessageBox.Show` 经 `ui_request.json`/`ui_response.json` 桥接到 ArkUI 覆盖对话框；`StorageDeviceSelector` 与社交入口显式降级；游戏线程固定 `InvariantCulture`。
- **F4 许可合规**：新增 `THIRD-PARTY-NOTICES.md`、`LICENSES/`（MIT、zlib、MS-PL、BSD-3、LGPL-2.1、Mono、FNA3D、FAudio、SDL2、Theorafile、libogg/libvorbis/libtheora）与 FFmpeg 重链接脚本 `native/relink-ffmpeg.sh`。
- **G4 文档**：新增 `docs/architecture.md`（含 Mermaid 分层/时序图）、`docs/troubleshooting.md`、`CONTRIBUTING.md`、Issue/PR 模板，以及 C1/C4/D4/C5/C6/D1/D6/F3/F5/G7 的矩阵与审计文档。
- **A3/D3**：监听窗口尺寸变化刷新安全区避让；列表与覆盖层按系统避让区（`TYPE_SYSTEM`）偏移。
- **D5 包体与内存**：新增 `scripts/payload/prune_runtime.py` 白名单裁剪托管负载（45.96 MB → 20.77 MB，176 文件），设备侧运行时副本 48 MB → 22 MB；`libSDL2.so`/`libtheorafile.so`/`libz.so` 执行 `llvm-strip --strip-unneeded`；HAP 约 57 MB → 32.08 MB。版本戳混入解包布局版本（`PAYLOAD_LAYOUT = 2`），`RuntimeUnpacker` 在版本变化时先清理旧运行时目录再解包，升级不再残留旧程序集。真机回归：冷启 747 ms、启动→RUNNING 367 ms、FPS 99.0/95.3、PSS 364.0 MB、CPU 11.4%。
- **E2 主题、布局与无障碍**：颜色全部资源化（`resources/base/element/color.json` 浅色 + `resources/dark/element/color.json` 深色，52 个语义色 token）；「关于」新增「外观」切换（跟随系统 / 浅色 / 深色，经 `ApplicationContext.setColorMode` 即时生效并持久化到 `theme.txt`）；宽屏（≥ 840 vp）列表自动切换两栏。
- **G5 代码质量**：首页列表改为 `List` + `LazyForEach`（自定义 `AppListSource` 数据源），仅构建可视区域条目，过滤/排序/状态变化按 key 增量刷新；`native/build-host-ohos.sh` 开启 `-Wall -Wextra` 并在 Linux 构建机重编 `libwprhost.so`（修复函数指针转型与未用参数 3 条告警后 0 告警）；`hap/entry/build-profile.json5` 的 `cppFlags` 同步开启 `-Wall -Wextra` 并清理入口 cpp 告警。
- **范围决定**：界面多语言（E6）**不在计划内**，界面保持中文优先；`zh_CN`/`en_US` 仅用于应用名与权限说明。
- **交接文档**：新增根目录 [`HANDOVER.md`](../HANDOVER.md)：现状速览、仓库外资产、剩余 13 项推进步骤、构建/测试/发版命令、关键设计决策与已知坑。
- **测试工具**：`scripts/perf/collect_perf.py`（冷启/启动/FPS/PSS/CPU）、`scripts/soak/run_soak.py`（longrun/launchcycle/bgfg/touch；`start_game` 在退出收尾未完成时自动重试点击，避免把「状态已 EXITED 但列表仍在收尾」的竞态误判为启动失败）。

## [0.1.0] - 2026-12-23

首个公开版本：Mono 6.12 + 自建 SDL2 OHOS fork + FNA3D/FAudio 的 WP7/8 XNA 运行器，支持 XAP 导入、WMA 转 OGG、全屏等比呈现、成就 toast、IsolatedStorage 沙箱与基础运行状态提示。
