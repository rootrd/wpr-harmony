# 性能基线（D1）

采集脚本：[`scripts/perf/collect_perf.py`](../scripts/perf/collect_perf.py)（一条命令：冷启动到首页、点击启动到 `RUNNING`、前台 FPS、PSS、CPU）。

```bash
HDC=/path/to/hdc python scripts/perf/collect_perf.py --seconds 30 --out perf.json
```

- **FPS 来源**：FNA `Game.Tick()` 每秒把帧计数原子写入 `$HOME/fps.txt`（`{"fps": 99.1, "time": "..."}`，随 v0.2.0 负载提供）；脚本采样该文件得到平均与 1 秒最低值。
- **内存**：`hidumper --mem <pid>` 的 `Total` 行 PSS（含 GL / 图形 / .hap / .so 等全部类别）。
- **CPU**：`hidumper --cpuusage <pid>` 进程表中的 `Total Usage`。
- **启动**：`aa start` → hilog `loadContent success`；点击「启动」→ `runtime_status.txt == RUNNING`。

## 基线记录

| 日期 | 构建 | 设备 | 样本 | 冷启→首页 | 启动→RUNNING | FPS 平均 | FPS 最低(1s) | PSS 平均 / 峰值 | CPU 平均 | 备注 |
|---|---|---|---|---|---|---|---|---|---|---|
| 2026-12-24 | v0.2.0-dev debug（payload `p-e39e62eb3368860b`） | MatePad Air（2800×1840，Maleoon 920，API 26） | Bejeweled LIVE 主菜单（24 s 采样，7 个 FPS 点） | 833 ms | 640 ms | 99.1 | 95.3 | 348.9 MB / 359.1 MB | 13.1% | 主菜单空闲场景；FPS 为 FNA Tick 频率（该场景未锁定 60） |
| 2026-12-24 | v0.2.0-dev debug + D5 精简（payload `p-42b42b50fa25d7bc`，176 文件 / 20.8 MB） | MatePad Air（同左） | Bejeweled LIVE 主菜单（24 s 采样，7 个 FPS 点） | 747 ms | 367 ms | 99.0 | 95.3 | 364.0 MB / 377.5 MB | 11.4% | 负载精简 + 原生库 strip 后；冷启/启动更快（解包 20.8 MB），PSS 在单次采样波动范围内（见下） |

**目标对照**：D1 验收要求 Bejeweled 在 2800×1840 目标 ≥ 55 FPS —— 当前主菜单场景实测平均 99.1 FPS / 最低 95.3 FPS，达标。实际游玩场景（棋盘动画 + 音乐）与 1% low/P99 帧时间可在 `--seconds 120` 并进入 PLAY→CLASSIC 后采集补充。

## 说明与后续

- 上表为单设备、单次采样的基线；后续版本按同一脚本、同一设备、同一场景对比（`--out` 保存 JSON）。
- PSS 包含 GL/图形内存（本样本约 193 MB GL + 62 MB Graph 类别），与 A4 中仅统计进程匿名内存的数值不同口径，不可直接比较。
- 性能回归判定建议：同场景 FPS 平均下降 > 10%、或冷启/启动耗时增加 > 30%、或 PSS 增长 > 15% 视为回退。
- 长稳（1 小时）内存斜率见 [`soak-report.md`](soak-report.md)。

## D5 包体与内存（2026-12-24）

| 指标 | 精简前 | 精简后 | 说明 |
|---|---|---|---|
| HAP（signed，debug） | 约 57 MB | **32.08 MB** | 目标 ≤ 50 MB 达标 |
| 原生库合计（`libs/arm64-v8a`） | 11.3 MB | **9.0 MB** | `libSDL2.so` 3.51→1.39 MB、`libtheorafile.so` 0.29→0.26 MB、`libz.so` 0.12→0.11 MB（`llvm-strip --strip-unneeded`，其余库原本已 strip） |
| 托管负载（`rawfile/wpr_runtime`） | 45.96 MB / 288 条目 | **20.77 MB / 176 文件** | `scripts/payload/prune_runtime.py` 白名单裁剪：去掉 ASP.NET、WinForms、WCF、Entity Framework、Mono.CSharp、Mono.Cecil.* 工具链、本地化卫星资源等 64 项 + 卫星目录；保留 FNA/WPR/Microsoft.Phone 及 XNA 常用 BCL 与全部 netstandard Facades |
| 设备侧运行时副本 `files/wpr/runtime` | 48 MB / 154 项 | **22 MB（du）/ 176 文件** | 版本变化时 `RuntimeUnpacker` 先清理旧目录再解包，升级不残留旧程序集（见下） |
| 冷启→首页 | 833 ms | **747 ms** | 首启解包量减少约 55% |
| 启动→RUNNING | 640 ms | **367 ms** | 同上 |
| FPS 平均 / 最低 | 99.1 / 95.3 | 99.0 / 95.3 | 无回退 |
| PSS 平均 / 峰值 | 348.9 / 359.1 MB | 364.0 / 377.5 MB | 单次采样差异（GL 类别占大头，见说明）；**未达到「冷态 PSS 下降 ≥ 15%」**，需在长稳中继续观察 |
| CPU 平均 | 13.1% | 11.4% | 无回退 |

- 裁剪脚本可重复执行且幂等：`python scripts/payload/prune_runtime.py`（干跑）、`--apply`（删除非白名单项）、`--check-closure`（检查保留程序集的 AssemblyRef 闭包）、`--manifest`（导出保留/移除清单）。白名单外的程序集全部在 git 历史中，可按需加回。
- 真机回归：升级安装（`hdc install -r`）后设备侧 `runtime` 目录由旧 154 项清理为 43 个顶层项（176 文件），版本戳 `p-42b42b50fa25d7bc`，`smoke_device.py` PASS（启动→RUNNING→前后台切换→无 crash.log）。
- 曾因裁剪掉 `System.Device.dll` 导致 Bejeweled 启动前预检报「缺少组件」，已加入白名单（14.8 KB）；后续裁剪后请先跑一次真机启动或按游戏程序集 AssemblyRef 复核。
