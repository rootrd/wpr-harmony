# 长稳（Soak）与回归报告（D6）

采集脚本：[`scripts/soak/run_soak.py`](../scripts/soak/run_soak.py)，支持四种模式与一键全跑：

```bash
HDC=/path/to/hdc python scripts/soak/run_soak.py --mode longrun --minutes 60 --out soak_longrun.json
HDC=/path/to/hdc python scripts/soak/run_soak.py --mode launchcycle --count 10
HDC=/path/to/hdc python scripts/soak/run_soak.py --mode bgfg --count 20
HDC=/path/to/hdc python scripts/soak/run_soak.py --mode touch --minutes 10
HDC=/path/to/hdc python scripts/soak/run_soak.py --mode all --out soak_all.json --markdown docs/soak-report.generated.md
```

| 模式 | 内容 | 通过标准 |
|---|---|---|
| `longrun` | 游戏持续运行，每 30 s 采样 pid/status/PSS | 全程 `RUNNING`、同一 pid、无 `crash.log`、PSS 斜率 < 1 MB/min |
| `launchcycle` | 菜单→退出游戏→确认退出→重新启动，N 次 | 同进程（same_pid == N）、无 `crash.log`、状态回到 `RUNNING` |
| `bgfg` | 切到系统计算器→手势返回前台，N 次 | 每次回到 `RUNNING`（被系统回收时自动重进），无 `crash.log` |
| `touch` | 游戏区域高频点击/滑动 10 分钟（每 200 ms 一击） | 全程 `RUNNING`，无 `crash.log` |

脚本同时统计 `hilog -x` 中本应用的 `E`/`F` 级日志行数。

## 已归档的运行结果

### 2026-12-24 · v0.2.0-dev（debug，payload `p-e39e62eb3368860b`）· MatePad Air（Maleoon 920 / API 26）

| 模式 | 规模 | 结果 | 数据 |
|---|---|---|---|
| 设备冒烟（`scripts/e2e/smoke_device.py`） | 1 次启动 + 切后台/回前台（计算器） | **PASS** | 启动 `RUNNING`，回前台 `RUNNING`（被系统回收后自动重进），`crash.log` 为空 |
| `launchcycle` | 2 次（短程验证） | 无崩溃完成 | `same_pid=1/2`（其中一次退出后重新启动落到了新的应用进程，无 `crash.log`），`avg_cycle_ms=9100`（含 UI dump 交互耗时） |
| 性能基线（`scripts/perf/collect_perf.py --seconds 24`） | 24 s | 通过 | 冷启→首页 833 ms，启动→`RUNNING` 640 ms，FPS 平均 99.1 / 最低 95.3，PSS 平均 348.9 MB，CPU 平均 13.1% |

> 上述为**短程验证**（用于校验脚本与回归冒烟）。完整的 1 小时 `longrun`、10 次 `launchcycle`、20 次 `bgfg`、10 分钟 `touch` 需在目标设备上连续占用约 90 分钟执行，本环境本次会话未跑完整时长；脚本已就绪，执行后把 `--markdown` 输出粘贴到本节即可归档。

### 2026-12-24 · v0.2.0-dev（debug，payload `p-42b42b50fa25d7bc` + 新 `libwprhost.so`/入口 cpp 零告警构建）· MatePad Air

| 模式 | 规模 | 结果 | 数据 |
|---|---|---|---|
| `launchcycle` | **10 次** | **PASS** | `same_pid=10/10`，`avg_cycle_ms=8929`（含每次菜单/确认退出/重新启动的 UI dump 交互耗时），无 `crash.log` |
| `bgfg` | **20 次**（计算器切后台→手势返回） | **PASS** | `recycled=20`（每次回前台均由系统重新拉起并被脚本自动重新进入游戏），20/20 回到 `RUNNING`，无 `crash.log`；`hilog_error_lines=90` 为 20 次进程回收重启期间的系统/框架日志，非崩溃 |
| `touch` | **10 分钟**（游戏区域随机点击，每 200 ms 一击 + 每 25 击一次滑动） | **PASS** | 10.0 分钟共 808 次点击，全程 `RUNNING`、同一进程、无 `crash.log`，`ok=true` |

> 本轮 `launchcycle --count 10`、`bgfg --count 20`、`touch --minutes 10` 均已按验收规模完成；仅 `longrun --minutes 60`（1 小时连续运行 + PSS 斜率）未在本轮执行。
>
> 备注：首次以 10 次规模运行 `launchcycle` 时脚本在 2–4 轮后报 `start_game failed; status EXITED`。排查确认是**测试脚本竞态**而非产品缺陷：native 先写 `EXITED`，ArkTS 侧 `finishSessionRelease` 稍后才把列表恢复为可交互，脚本在收尾窗口内点击「启动」被产品按互斥逻辑拒绝（提示「游戏正在启动、运行或收尾中」）。已在 `scripts/soak/run_soak.py` 的 `start_game()` 中改为「点击后 3 秒内确认状态进入 `STARTING/RUNNING`，否则重试点击」，随后 10/10 通过。

### 历史相关记录（v0.2.0-dev 前序验证，详见 `WPR-完善目标清单.md` A1/A2/A4 条目）

- A1 会话收尾：release 签名包 40/40 连续同进程通过（常规 1.2–2.2 s + 激进 0.8–1.9 s），dev 构建激进时长 80/80 同 PID。
- A2 前后台：20 次切换 `pause=20 resume=20 frames_bg=0 frames_fg=40`，无 `crash.log`。
- A4 会话与重复启动：Bejeweled 连续 10 轮同 PID，线程 38–40、fd 56–57 稳定，`dmabuf`/4KB ashmem 段增量 0，PSS 相对首轮 +8.8%（收敛于 97.5–98.0 MB 平台期）；跨游戏 8 场（4 款不同二进制）无需重启进程。

## 判定与后续

- 每次发版前至少执行：`smoke_device.py` + `launchcycle --count 10` + `bgfg --count 20`；版本号变更较大时补 `longrun`。
- 结果文件（`*.json`）与生成的 Markdown 一并归档到 `docs/soak/`。
