# 兼容性矩阵与样本库（C1）

> 样本只登记**用户自购/已解密**的合法 WP7/8 XAP 与自建测试游戏；本仓库不附带任何游戏本体、不解密 DRM。
> 每新增一款样本，按本页「登记流程」补一行，失败条目必须有归因（缺 API / RuntimeType / Silverlight / DRM / 驱动 / 其他）。

## 环境

- 设备：HUAWEI MatePad Air（2800×1840，Maleoon 920，GLES 3.2），HarmonyOS API 26
- 构建：`release`（v0.2.0，`versionCode 1000200`）与 `debug`
- 首次导入前建议清空旧数据或使用新 Profile，避免旧版本残留影响归因

## 当前验证记录

| # | 游戏 / 样本 | 类型 | RuntimeType | 导入 | 主菜单 | 可游玩 | 失败原因 / 归因 | 备注 |
|---|---|---|---|---|---|---|---|---|
| 1 | Bejeweled LIVE（自购已解密 XAP，46 MB） | WP7 XNA 4.0（2D SpriteBatch、RenderTarget、WMA 音乐、成就） | XNA | ✅ | ✅ | ✅（PLAY→CLASSIC→8×8 棋盘可操作） | — | 主验收样本；前后台 20 次、同 PID 连退 40 次、跨游戏 8 场无重启见 A1/A2/A4 记录 |
| 2 | testgame（自建，`testgame/`） | 自建 XNA 冒烟（SpriteBatch + SoundEffect） | XNA | ✅ | ✅ | ✅ | — | 合成最小包，`tests/unit` 夹具同源 |
| 3 | OrbitGame / PulseGame / TestGame（自建渲染/逻辑压测变体） | 自建 XNA | XNA | ✅ | ✅ | ✅ | — | A4 跨游戏连续 8 场（4 款不同二进制）同 PID 通过 |
| 4 | RenderProbe（自建，渲染覆盖回放，见 `docs/render-coverage.md`） | 自建 XNA（RenderTarget 多格式 / DrawUserPrimitives / BasicEffect / 3D / 大纹理） | XNA | ⏳ | ⏳ | ⏳ | 待真机回放 | 用例设计见渲染覆盖文档 |
| 5 | InputProbe（自建，输入覆盖，见 `docs/input-matrix.md`） | 自建 XNA（多点触控 / 手势 / 键盘 / 文本输入） | XNA | ⏳ | ⏳ | ⏳ | 待真机回放 | 用例设计见输入矩阵文档 |

**指标对照（C1 验收）**：≥ 8 款进主菜单、≥ 5 款可实际游玩、失败 100% 有归因。
当前合法样本为 1 款商业游戏 + 自建样本；受「仅使用合法已解密 XAP」约束，尚无 10–15 款商业样本来源，**样本数量指标未达成**，但失败归因分类与登记流程已就绪（见下）。新增样本后只需在表内追加行。

## 失败归因分类（导入/启动阶段自动归类）

| 归因 | 触发阶段 | 错误码 / 日志特征 | 处理 |
|---|---|---|---|
| 非 XNA（Silverlight） | 导入解析 | `E_RUNTIME_SILVERLIGHT` | 明确不支持（非目标） |
| DRM / 加密 | 导入解析 | `E_DRM` / `E_ZIP_ENCRYPTED` | 提示使用已购/已解密包 |
| 包损坏 / 伪造 / 截断 / 危险条目 | 导入解析与安装 | `E_ZIP` / `E_ZIP_UNSAFE` / `E_MANIFEST_UNREADABLE` / `E_ENTRY_MISSING` 等 | 拒绝且不落盘（F2/C3） |
| 清单缺字段 | 导入解析 | `E_NO_*` / `E_BAD_PRODUCTID` / `E_RUNTIME_UNSUPPORTED` | 提示包来源异常 |
| 缺 API / 缺程序集 | 启动 / 运行 | `runtime_status.txt` 的 `ERROR:E_GAME_LOAD_FAILED` / `E_GAME_EXCEPTION`，`game.log` 中的 `MissingMethodException`/`TypeLoadException` | 记录缺失成员，评估 `managed/Core` 适配 |
| 驱动 / GLES 能力 | 启动 / 首次绘制 | `E_GLES_UNSUPPORTED`、`crash.log` 中 GL 驱动帧 | 见 `docs/device-matrix.md` 降级与报错策略 |
| 音频编码不支持 | 启动前转码 | `game.log` / `wma_convert.json` 中转换失败，回退静音 OGG + `.original` | 见 `docs/audio.md` |
| 其他（游戏自身崩溃 / 超时 / OOM） | 运行 | `E_GAME_EXCEPTION` / `E_OOM` / `crash.log` | 附诊断包反馈 |

## 新增样本登记流程

1. 使用**自购并已解密**的 XAP；记录游戏名、版本、RuntimeType（`WMAppManifest.xml`）、XNA 版本、用到的 XNA 特性（SpriteBatch / RenderTarget / DrawUserPrimitives / Effect / Model / Touch / MediaPlayer / IsolatedStorage / HiDef）。
2. 安装同名 debug 或 release 构建，导入并记录导入结果（成功 / 拒绝时的错误码）。
3. 启动并观察：进入主菜单 → 试玩 2 分钟（触控、音频、退出、再次进入）。
4. 退出后导出诊断（关于 → 导出诊断），把 `runtime_status.txt`、`game.log` 摘要、必要时的 `crash.log` 与截图归档到 `docs/samples/<编号>/`（**不含游戏本体**）。
5. 在本表追加一行，失败时归入上表某一类；缺 API 的条目在 `managed/Core` 建 Issue 并标注缺失成员。
