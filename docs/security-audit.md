# 沙箱数据边界与安全审计（F3 / F2 复核）

应用不申请存储/网络权限，全部数据位于应用沙箱 `files/`（沙箱根由系统按 bundle 隔离：`/data/app/el2/100/base/com.rootrd.wpr/haps/entry/files/`）。本页记录宿主、托管层、安装器对文件路径的处理方式与审计结论。

## 路径使用清单

| 组件 | 接口 / 位置 | 作用范围 | 结论 |
|---|---|---|---|
| 宿主 `libwprhost.so` | `setenv("HOME", dataRoot)`、`XDG_CONFIG_HOME`、`XDG_DATA_HOME`、`MONO_PATH` | `dataRoot = files/wpr`；Mono 的 IsolatedStorage 桌面回退路径、配置、日志全部落在沙箱内 | ✅ 不写沙箱外 |
| 宿主 | `launch.cfg`（`files/wpr/launch.cfg`） | `installDir` / `entryPoint` / `runtimeDir` 由 ArkTS 生成，宿主按原样使用；`installDir` 由 `WprCore` 固定为 `files/wpr/apps/<productId>` | ✅ 参数可信来源为本应用 |
| 宿主 | `game.log*`、`runtime_status.txt`、`quit_requested`、`wma_convert.json` | `dataRoot` 或游戏安装目录内 | ✅ |
| 托管 `IsolatedStorageFile` | `IsolatedStore/<ProductId>/AppFiles/` | ProductId 来自 `WMAppManifest` 的 `ProductID`，经 `WprCore` 校验（`E_BAD_PRODUCTID` 拒绝含路径分隔符/`..`/长度异常的值；安装目录名为 `apps/<productId>`） | ✅ 两游戏存档按目录隔离，互不可见；卸载可选清理 |
| 托管 `IsolatedStorageSettings` / `Configuration` | `Database/achievements.json`、`notifications.jsonl`、`config.json` | `DataStorePath = dataRoot` | ✅ |
| 托管 `TitleContainer`（FNA 补丁） | 游戏安装目录内资源查找（大小写不敏感） | 仅 `installDir` 拼接后的相对路径；`..` 规范化后若逃出安装目录则回退到空流 | ✅ 见 `patches/fna-ohos.patch` 的 `TitleContainer.cs` hunk |
| 托管 `ApplicationPatcher`（Mono.Cecil） | 仅遍历 `installDir` 下程序集并写 `.wpr_patched` | 安装目录内 | ✅ |
| NAPI 安装器 `libentry.so` | `parseXap(xapPath)` / `startInstall(xap, destDir)` | `xapPath` 来自系统 `DocumentViewPicker` 授权的 URI 拷贝；`destDir` 固定为 `files/wpr/apps/<productId>`（由 `WprCore` 拼出并做 ProductId 校验） | ✅ |
| NAPI `ZipReader`（F2） | 解压目标 | `SafeRelativeName` 拒绝绝对路径、盘符、`..`、空名、控制字符、非法 UTF-8；拒绝重名/大小写冲突；条目数 ≤ 20000、单条目 ≤ 512 MiB、总解压 ≤ 2 GiB、压缩比 ≤ 200:1；逐条目 CRC32 校验；失败/取消 `RemoveTree(destDir)` | ✅ 恶意包不能越界写或撑爆磁盘（`tests/unit` 覆盖） |
| NAPI WMA 转换 | `startWmaConvert(installDir)`、`countPendingWma` | 仅 `installDir` 内 `.wma` 与 `.wpr_ogg_tmp`/`.original` | ✅ |
| FFmpeg `libwprconv.so` | 输入/输出路径由宿主传入，仅打开这两个文件；`--disable-network --disable-protocol=all` 仅保留 `file` 协议 | 无网络能力 | ✅ |
| ArkTS 导出诊断 / 崩溃导出 | 写入应用沙箱 `diag_stage`/`diagnostics.zip` 后经 `DocumentViewPicker.save` 拷贝到用户选择的位置 | 仅用户主动操作时离开沙箱 | ✅ 无敏感信息（版本、设备型号、状态、日志） |
| FNA 帧统计（`fps.txt`） | `$HOME/fps.txt` | 仅 fps 数值与时间 | ✅ |

## 越权测试用例（验收对应）

1. **读取沙箱外路径**：构造 `WMAppManifest.xml` 中 `ProductID` 为 `../../etc` 的测试 XAP → `E_BAD_PRODUCTID` 拒绝（无目录创建）。
2. **解压越界**：`tests/unit` 的 `traversal.xap`（`../evil.txt`）、`abs_path.xap`（`/data/local/tmp/x`）→ `E_ZIP_UNSAFE`，且不创建任何目标文件（`test_zip_safety` 断言 `RemoveTree` 清理）。
3. **游戏存档隔离**：Bejeweled（`ea9a24ad-...`）与自建游戏（不同 ProductId）各自写入 `IsolatedStore/<ProductId>/AppFiles/`；A4 跨游戏验证中 OrbitGame 的 IsolatedStorage 计数与另一游戏互不可见。
4. **卸载清理**：`doUninstall(app, deleteSave=true)` 删除安装目录、`IsolatedStore/<ProductId>`、`Database/achievements.json` 中该游戏的成就记录（`WprCore.deleteAchievementsFor`）；`runtime` 保留。
5. **网络**：`module.json5` 无网络权限；`libwprconv.so` 构建时 `--disable-network`；托管层无 HTTP 访问（探索/在线服务为显式 no-op，见 C7）。

## 残余风险与说明

- 游戏运行在 Mono 进程内，与本应用同一 uid，理论上可由游戏自身代码直接写 `dataRoot` 下其它文件（WP 游戏本身无恶意代码假设；应用不是安全边界）。两游戏存档的「互不可见」由各游戏使用自己的 `IsolatedStore/<ProductId>` 目录保证，而非操作系统级隔离。
- 不提供 Silverlight、DRM 解密或游戏本体内置；导入包校验失败不会产生列表项或残留目录。
- 诊断包只包含版本、设备型号/系统、状态、日志与成就摘要，不含账号、网络标识或用户文件。
