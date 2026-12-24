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
- **G2**：GitHub Actions CI（单测、生成文件一致性、补丁格式、托管层构建）与 tag 发布草稿工作流。

## [0.1.0] - 2026-12-23

首个公开版本：Mono 6.12 + 自建 SDL2 OHOS fork + FNA3D/FAudio 的 WP7/8 XNA 运行器，支持 XAP 导入、WMA 转 OGG、全屏等比呈现、成就 toast、IsolatedStorage 沙箱与基础运行状态提示。
