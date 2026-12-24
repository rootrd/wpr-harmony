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

**目标对照**：D1 验收要求 Bejeweled 在 2800×1840 目标 ≥ 55 FPS —— 当前主菜单场景实测平均 99.1 FPS / 最低 95.3 FPS，达标。实际游玩场景（棋盘动画 + 音乐）与 1% low/P99 帧时间可在 `--seconds 120` 并进入 PLAY→CLASSIC 后采集补充。

## 说明与后续

- 上表为单设备、单次采样的基线；后续版本按同一脚本、同一设备、同一场景对比（`--out` 保存 JSON）。
- PSS 包含 GL/图形内存（本样本约 193 MB GL + 62 MB Graph 类别），与 A4 中仅统计进程匿名内存的数值不同口径，不可直接比较。
- 性能回归判定建议：同场景 FPS 平均下降 > 10%、或冷启/启动耗时增加 > 30%、或 PSS 增长 > 15% 视为回退。
- 长稳（1 小时）内存斜率见 [`soak-report.md`](soak-report.md)。
