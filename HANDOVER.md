# 转手文档（HANDOVER）

> 更新时间：2026-12-24 · 仓库：`rootrd/wpr-harmony`（`main`）· 代码提交：`19e4ba5`（其后为文档提交，以 `git log` 为准）
> 版本：`0.2.0`（`versionCode 1000200`，尚未打 tag / 发布 0.2.0 Release；线上最新 Release 仍为 `v0.1.0`）
> 运行时负载版本：`p-42b42b50fa25d7bc`（176 文件 / 21,780,008 字节）
> 目标设备：HUAWEI MatePad Air（2800×1840，Maleoon 920，GLES 3.2，HarmonyOS API 26），包名 `com.rootrd.wpr`

本文档面向**接手继续开发/发版的人**：先看第 0 节「一页速览」，再按需读第 3 节（剩余工作）与第 5 节（设计决策）、第 6 节（已知坑）。更细的技术细节在 `docs/` 下各专项文档中。

---

## 0. 一页速览

| 项 | 现状 |
|---|---|
| 产品 | 把 WP7/8 XNA 游戏运行器 WPR 移植到 HarmonyOS：Mono 6.12 JIT + 自建 SDL2 OHOS fork + FNA3D/FAudio + ArkTS 壳 |
| 验证样本 | 仅 **Bejeweled LIVE**（已解密 XAP，主验收样本）+ 自建 `testgame/` 与压测变体；**没有**其他商业样本 |
| 目标清单 | 43 项：**29 项已交付（✅）**、**1 项主动放弃（E6 国际化）**、**13 项部分完成/依赖外部条件（◐）** |
| 构建 | Windows 本机用 `build_publish.sh debug\|release`（临时注入签名）；仓库本身 `signingConfigs: []` |
| 原生库重编 | Linux 构建机 `ssh ego`（免密）；宿主库在 `~/wpr-g5` 同工具链重编，`-Wall -Wextra` 0 告警 |
| 真机测试 | `smoke_device.py`（冒烟）、`collect_perf.py`（性能）、`run_soak.py`（长稳），均通过 `HDC` 环境变量指定 `hdc.exe` |
| 实机基线 | 冷启→首页 747 ms、启动→RUNNING 367 ms、FPS 99.0/最低 95.3、PSS 364.0 MB、CPU 11.4%；HAP 32.08 MB（debug）/ 31.62 MB（release，`8fe4815` 时测得） |
| 长稳 | `launchcycle ×10`、`bgfg ×20`、`touch 10 min` 全部 PASS；`longrun 60 min` 本轮已启动、结果待归档（见 3.1） |
| 最大风险 | 兼容性样本仅 1 款；正式发布 Profile 下 JIT 未验证；最新提交只在 debug 包上做了完整走查（release 需重打冒烟） |

---

## 1. 交接资产位置

### 1.1 仓库内（`wpr-publish/`，即 GitHub `rootrd/wpr-harmony`）
- `hap/`：HarmonyOS 工程（ArkTS + NAPI C++，API 26）。
- `managed/Core/`：WPR 托管层适配源码（netstandard2.0）；`patches/`：FNA / SDL2 / FNA3D 相对上游的补丁；`native/`：宿主与原生构建脚本。
- `scripts/`：`gen_payload_version.py`、`payload/prune_runtime.py`、`release/`、`e2e/`、`perf/`、`soak/`。
- `tests/unit/`：XAP 校验夹具 31 种 + ZIP 安全断言 12 项（Linux/macOS 上 `bash tests/unit/run.sh`）。
- 文档：`README.md`、`docs/CHANGELOG.md`、`docs/architecture.md`、`docs/troubleshooting.md`、`docs/compatibility.md`、`docs/device-matrix.md`、`docs/render-coverage.md`、`docs/audio.md`、`docs/input-matrix.md`、`docs/performance.md`、`docs/soak-report.md`、`docs/security-audit.md`、`docs/release-signing.md`、`docs/release-checklist.md`、`THIRD-PARTY-NOTICES.md`、`LICENSES/`。
- 本文件 `HANDOVER.md`。

### 1.2 仓库外的本机资产（`C:/Users/Administrator/WorkBuddy/2026-12-23-12-35-19/`）
| 路径 | 内容 | 注意 |
|---|---|---|
| `WPR-完善目标清单.md` | 43 项目标逐项现状/目标/验收/完成说明，**进度台账以它为准** | 不在仓库内；发版/推进后同步更新 |
| `WPR-HarmonyOS-移植计划书.md` | 总体计划，§13 为各批次实施记录 | 同上 |
| `wpr-harmony/` | 改造前的 HarmonyOS 工程，`build-profile.json5` 内含**真实签名配置引用**（证书/Profile 路径与加密口令） | **签名材料，严禁提交进仓库** |
| `wpr-runtime/` | 原生构建源树：`fna-src/`、`mono-ohos/`、`out/`、`host/` 等 | 仓库根 `fna-src` 是指向它的 junction（已 gitignore） |
| `wpr-managed/`、`wpr-testgame/` | 托管层/测试游戏的原始开发目录 | 以仓库 `managed/`、`testgame/` 为准 |
| `research/`、`saibankan-hap/` | 前期调研与此前无关工程 | 可忽略 |

### 1.3 本机工作区（`C:/Users/Administrator/WorkBuddy/2026-12-24-12-56-02/`）
| 文件 | 用途 |
|---|---|
| `build_publish.sh debug\|release` | 本机构建封装：备份 `hap/build-profile.json5` → 临时注入 `wpr-harmony/build-profile.json5` 的 `signingConfigs` → `hvigorw assembleHap` → `trap` 恢复；日志在 `/tmp/hvigor_build.log` |
| `dev.py texts\|tap\|shot\|sh` | 设备小工具：`uitest dumpLayout` 列文案/按文案点击/`hdc shell` 执行命令 |
| `perf_d5.json`、`soak_*.json`、`soak_*.md` | 本轮性能/长稳原始结果（部分已回填到 `docs/`） |
| `patch_index_a.py`、`patch_index_b.py`、`soak_dbg.py` | 一次性改码/调试脚本，仅作历史参考，未入仓 |
| `.workbuddy/memory/2026-12-24.md` | 本日工作日志（含排查过程与教训） |

### 1.4 Linux 构建机与真机
- **Linux 构建机**：`ssh ego`（`192.168.100.232:22`，用户 `user`，`~/.ssh/id_ed25519` 免密，`~/.ssh/config` 另有 `ego-pub`/`ego-cloud` → `124.70.129.238:2222`）。
  - `~/wpr-runtime/`：原始构建环境（`mono-ohos/`、`ohos/sysroot` 等，**未改动**）；
  - `~/wpr-g5/`：G5 重编宿主用的工作目录（含 `host/wpr_host.cpp`、`build-host-ohos.sh`、`out/libwprhost.so`）；
  - 用途：`tests/unit/run.sh`、重编宿主 `libwprhost.so`、需要 Mono/OHOS sysroot 的 C/C++ 构建。不要存放签名私钥以外的东西到仓库。
- **真机**：`hdc list targets` 当前为 `192.168.100.102:36135`（无线调试）。`hdc.exe` 固定在 `C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`。设备上已安装最新 debug 包（含 G5/主题/懒加载修改）。
- ⚠️ 设备 shell **无法写入**应用沙箱（`/data/app/el2/100/base/com.rootrd.wpr/...` 只读访问），无法直接注入 `ui_request.json` 测对话框，也无法 `file recv` 截图（快照命令被安全策略拦截）——UI 断言一律用 `uitest dumpLayout`（`dev.py texts`）。

---

## 2. 当前状态（已完成什么）

### 2.1 目标清单进度（详见 `WPR-完善目标清单.md` 文末「2026-12-24 完成情况」）
- **✅ 已交付 29 项**：#1–#20（全部 P0 9 项 + P1 的 G6/B2/E1/E5/B6/G3/G2/C3/F2/B5/B3/D1/E4/F4）、#25、#27、#31、#33、#36 G5、#37 C7、#39 E3、#40 C8、#43 G4。
- **✖ 主动放弃 1 项**：**#41 E6 界面国际化**（2026-12-24 决定：产品中文优先，不做英文界面；仅保留既有 `zh_CN`/`en_US` 应用名与权限说明资源）。
- **◐ 剩余 13 项**（逐项见第 3 节）：C1、C4、D4、C5、C6、A3、D3、D6、F5、D2、D5、E2、G7。

### 2.2 v0.2.0 关键交付（按主题，详细见 `docs/CHANGELOG.md`）
- **稳定性**：异步解包 + 原子版本戳；WMA 后台并发预转换 + 单曲失败静音兜底；崩溃 `crash.log` 与下次启动横幅；会话退出协议（子 AppDomain 卸载、SDL 资源释放、同 PID 连退）；前后台停帧/释放音频焦点/`ResetElapsedTime`。
- **导入与存储**：ZIP 安全校验（路径穿越/重名/压缩比/CRC/取消清理）、DRM/Silverlight 识别、错误码 `E_*` 中文提示；安装可取消、空间预检、覆盖提示；存储弹窗（占用/重建运行时/清日志）；卸载二次确认（可选删存档与成就）。
- **体验**：游戏内「菜单」覆盖层（继续/音量/FPS/退出）；应用列表搜索、排序、状态/占用/上次运行；成就中心（`Database/achievements.json`）；「关于」（版本/更新日志/许可/诊断导出）。
- **C7 WP 能力**：振动（`VIBRATE` 权限 + `@ohos.vibrator`）、`Guide` 消息框/输入框与 `MessageBox` 经文件桥到 ArkUI 对话框、社交/商店/存储选择器显式降级、`CultureInfo.InvariantCulture`。
- **D5 体积**：`prune_runtime.py` 白名单裁剪负载（45.96 → 20.77 MB / 176 文件）、`llvm-strip` 原生库（11.3 → 9.0 MB）、HAP 57 → 32.08 MB；负载布局版本 `PAYLOAD_LAYOUT=2`，版本不一致时清旧目录重解包（修复升级残留）。
- **E2 主题**：52 个语义色 token 双套资源（`resources/base` 浅色、`resources/dark` 深色），「关于 → 外观」跟随系统/浅色/深色（`setColorMode` + `theme.txt` 持久化）；宽屏 ≥ 840 vp 两栏。
- **G5 质量**：`List + LazyForEach`（`AppListSource`）；宿主与入口 cpp 开启 `-Wall -Wextra` 且 0 告警（宿主在 `ego` 重编，新 `libwprhost.so` md5 `edd45150…`）。

### 2.3 实测数据（`docs/performance.md`、`docs/soak-report.md`）
- 性能（Bejeweled 主菜单 24 s 采样，精简后 debug）：冷启→首页 747 ms、启动→RUNNING 367 ms、FPS 平均 99.0 / 最低 95.3、PSS 平均 364.0 MB / 峰值 377.5 MB、CPU 11.4%。
- 长稳（本轮）：`launchcycle ×10` PASS（`same_pid=10/10`，avg 8929 ms）；`bgfg ×20` PASS（recycled 20，20/20 回 RUNNING）；`touch 10 min` PASS（808 次点击，全程 RUNNING，无 `crash.log`）；冒烟 PASS。
- 历史记录：A1 退出收尾 40/40 同 PID、A2 前后台 20 次、A4 跨游戏 8 场无重启，见 `docs/soak-report.md`。

---

## 3. 剩余 13 项：现状、缺什么、怎么推进

| # | 项 | 现状 | 缺什么 / 下一步 | 参考 |
|---|---|---|---|---|
| 30 | D6 长稳 | 10 次退出循环 / 20 次前后台 / 10 分钟触摸全部 PASS | **仅差 60 分钟 `longrun`**：`HDC=<hdc> python scripts/soak/run_soak.py --mode longrun --minutes 60 --out soak_longrun60.json --markdown soak_longrun60.md`，把结果追加到 `docs/soak-report.md`（判定：全程 RUNNING、同 PID、无 `crash.log`、PSS 斜率 < 1 MB/min）。本轮已启动一次，若交接时未归档请补跑 | `docs/soak-report.md` |
| 21 | C1 兼容性矩阵 | 归因分类、登记流程、错误码映射已就绪；仅 1 商业 + 自建样本 | 收集**合法已解密**商业 XAP 至 8 款进主菜单 / 5 款可玩（仓库不含游戏本体）；每款按 `docs/compatibility.md` 登记并归因；失败项记缺失 API 到 `managed/Core` | `docs/compatibility.md` |
| 22 | C4 渲染覆盖 | R1–R11 用例与降级策略已写；`RenderProbe` 未建/未回放，**着色器缓存未实现** | ①按 `docs/render-coverage.md` 写 `RenderProbe` XNA 工程并真机回放；②在 FNA/FNA3D 侧实现效果/着色器缓存（可参考 FNA `Effect` 二进制缓冲缓存到 `files/wpr/shader_cache`，带版本键） | `docs/render-coverage.md` |
| 23 | D4 跨 GPU | 上下文失败错误码、GLES 3.0 降级策略、矩阵模板已有 | 第二台 GLES 3.0 设备（Adreno/Mali 手机）跑 Bejeweled + testgame 各 3 次，记录 GPU/GLES 到 `docs/device-matrix.md` | `docs/device-matrix.md` |
| 24 | C5 音频 | 编码支持表与语义核对清单；WMA→OGG、音频焦点已验 | 8 路并发/延迟实测；**MP3 未接入**；若接入需扩展 `libwprconv.so`（FFmpeg configure 加 mp3 解码并更新 `relink-ffmpeg.sh` 与 NOTICES） | `docs/audio.md` |
| 26 | C6 输入 | 软键盘桥、返回键、单击映射已验；输入矩阵与 InputProbe 清单 | 外设条件下逐项测：多点触控/手势、手柄（GameControllerKit）、键鼠、软键盘；可选做 InputProbe | `docs/input-matrix.md` |
| 28 | A3 窗口几何 | 监听 `windowSizeChange` 更新安全区/宽度；SDL 随 surface 变化 | 真机分屏/自由窗口/折叠屏（如有）验证呈现与触控坐标；记录 `docs/device-matrix.md` | `Index.ets` `updateSafeArea` |
| 29 | D3 安全区 | `TYPE_SYSTEM` 避让用于头部、菜单胶囊、toast、FPS、转码浮条 | 挖孔/刘海手机实测不遮挡；无设备时保持现状 | `Index.ets` `topInset` |
| 32 | F5 正式签名 | 流程/纪律/发布说明模板/上架清单已在 `docs/release-signing.md` | 账号侧正式 Profile + 证书 → 构建 release → 装到**未开开发者模式**设备验证 `prctl(0x6a6974)` JIT 放行（最关键风险）；再走上架 | `docs/release-signing.md` |
| 34 | D2 高刷 | 后台停帧/音频挂起已验 | 交换间隔/刷新率调优与实测：看 FNA3D/SDL 的 `SDL_GL_SetSwapInterval` 默认 vsync；在 90/120 Hz 面板上对比 FPS、CPU、PSS；必要时在覆盖层加「帧率上限/垂直同步」开关 | `docs/performance.md` |
| 35 | D5 包体/内存 | HAP 32 MB（达标）、负载 −55%、原生库 strip；冷启/启动显著变快 | 未达「冷态 PSS 下降 ≥ 15%」：PSS 364 MB 大头是 GL/驱动缓冲，需用 `hidumper --mem` 分类（GL/Graphic/ArkUI）找可降项；30 分钟斜率由 D6 longrun 给出后回填 | `docs/performance.md` |
| 38 | E2 无障碍 | 主题三态、两栏、52 色资源、主题按钮朗读完成 | 系统字体 200% 下逐屏检查不截断/不重叠（设置→字体大小，改完 `uitest dumpLayout` 看 bounds 是否溢出）；给其余按钮补 `accessibilityText` | `docs/architecture.md` |
| 42 | G7 API 20–24 | 仅 API 26 单一基线；下探步骤已写 | 需要 API 20–24 设备/模拟器；按 `docs/device-matrix.md` 降 `compatibleSdkVersion` 并回归 | `docs/device-matrix.md` |

> 可立即做的优先顺序建议：**D6 longrun 补跑归档 → 最新提交的 release 构建 + 冒烟 → E2 字体 200% 验证 → C4 着色器缓存/RenderProbe → D2 高刷**；其余等设备/账号/样本条件。

---

## 4. 构建、测试与发布

### 4.1 本机构建（Windows）
```bash
cd /c/Users/Administrator/WorkBuddy/2026-12-23-12-35-19/wpr-publish
bash /c/Users/Administrator/WorkBuddy/2026-12-24-12-56-02/build_publish.sh debug    # 或 release
# 产物：hap/entry/build/default/outputs/default/entry-default-signed.hap
"C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe" install -r hap/entry/build/default/outputs/default/entry-default-signed.hap
```
- 脚本会临时把 `wpr-harmony/build-profile.json5` 的 `signingConfigs` 注入仓库的 `hap/build-profile.json5` 并在退出时恢复；`git status` 不应出现 `build-profile.json5` 改动。
- 构建日志 `/tmp/hvigor_build.log`；`wmic.exe 被安全策略拦截` 之类的提示不影响结果，以 `BUILD SUCCESSFUL` 为准。
- JDK 25 / DevEco 自带 Node / `hvigorw` 路径已写死在脚本里，换机需改。

### 4.2 改托管层或负载后（每次都要）
1. `dotnet build managed/Core/WPR.Launcher/WPR.Launcher.csproj -c Release`（其余工程同理；`FNA.Core.csproj` 通过仓库根 `fna-src` junction → `wpr-runtime/fna-src` 引用，路径 `../../../fna-src/`）。
2. 把新 `FNA.dll`、`Microsoft.Phone.dll`、`Microsoft.Xna.Framework.GamerServices.dll`、`WPR.Common.dll`、`WPR.Launcher.dll`、`WPR.WindowsCompability.dll` 等复制到 `hap/entry/src/main/resources/rawfile/wpr_runtime/`。
3. `python scripts/gen_payload_version.py`（生成 `PayloadVersion.ets`；忘了跑设备不会重解包，CI 会 `--check` 失败）。
4. 若裁剪过负载，跑 `python scripts/payload/prune_runtime.py --check-closure`，并真机启动验证（**白名单不要删 `System.Device.dll`、`System.Xml.Serialization.dll`、`System.Xml.Linq.dll`**，曾删 `System.Device.dll` 导致 Bejeweled 预检报缺组件）。

### 4.3 原生库
- **宿主 `libwprhost.so`**（有 Linux 构建机时）：
  ```bash
  tar -C native -cf - host build-host-ohos.sh | ssh ego 'tar -C ~/wpr-g5 -xf -'
  ssh ego 'cd ~/wpr-g5 && MONO_PREFIX=~/wpr-runtime/mono-ohos SYSROOT=~/ohos/sysroot \
    CXX_INCLUDE=~/ohos/cxx/c++/v1 OUT=~/wpr-g5/out HOST_SRC=~/wpr-g5/host/wpr_host.cpp \
    bash build-host-ohos.sh'
  scp ego:~/wpr-g5/out/libwprhost.so hap/entry/libs/arm64-v8a/libwprhost.so
  ```
  改 `native/host/wpr_host.cpp` 后必须重编并替换仓库二进制；`build-host-ohos.sh` 已带 `-Wall -Wextra`（应 0 告警）。
- **入口 cpp**（`hap/entry/src/main/cpp`）由 hvigor 构建，`hap/entry/build-profile.json5` 的 `cppFlags` 已带 `-Wall -Wextra`。
- **FNA / FNA3D / SDL2 / Mono**：按 `README.md`「重新编译原生组件」与 `docs/architecture.md`；FNA 补丁生成：在 `wpr-runtime/fna-src` 改完后 `git diff | grep -v '^index ' > ../../wpr-publish/patches/fna-ohos.patch`（LF 行尾；CI 用 `patch -p1` 校验）。
- **FFmpeg 重链接**：`bash native/relink-ffmpeg.sh`（参数与随包完全一致，见 `THIRD-PARTY-NOTICES.md`）。

### 4.4 主机单测与真机脚本
```bash
# 主机单测（需 g++/zlib；Windows 本机没有 g++ 时在 ego 或 CI 上跑）
bash tests/unit/run.sh
python scripts/gen_payload_version.py --check
python scripts/release/bump_version.py --print

# 真机（HDC 指向 hdc.exe；设备需已安装包并连上无线调试）
HDC="C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe" python scripts/e2e/smoke_device.py
HDC=".../hdc.exe" python scripts/perf/collect_perf.py --seconds 24 --out perf.json
HDC=".../hdc.exe" python scripts/soak/run_soak.py --mode launchcycle --count 10
HDC=".../hdc.exe" python scripts/soak/run_soak.py --mode bgfg --count 20
HDC=".../hdc.exe" python scripts/soak/run_soak.py --mode touch --minutes 10
HDC=".../hdc.exe" python scripts/soak/run_soak.py --mode longrun --minutes 60 --out soak_longrun60.json
```
- 脚本按「设备上已安装的测试游戏卡片」操作（点「启动」/「菜单」→「退出游戏」→确认「退出」），**设备上至少保留一个可启动的游戏**（当前为 Bejeweled LIVE）。
- `bgfg` 依赖系统计算器（`com.huawei.hmos.calculator` / `CalculatorAbility`），换设备可用 `WPR_BG_BUNDLE`/`WPR_BG_ABILITY` 覆盖。

### 4.5 发版（0.2.0 尚未执行）
按 `docs/release-checklist.md`：确认清单与 `CHANGELOG` → `gen_payload_version.py`（若负载改动）→ `bump_version.py <新版本>`（会刷新 `BuildInfo.ets` 的 commit/时间；**当前 `BuildInfo.ets` 停在 `b8169b9`，发版前务必刷新**）→ `bash tests/unit/run.sh` → `scripts/release/release.sh <版本>`（需 `WPR_SIGNING_PROFILE`/`WPR_SIGNING_CONFIG_JSON`，材料不入库）→ 真机冒烟 → 补 Release 说明。`release.yml` 在打 tag 时创建草稿 Release。

---

## 5. 关键实现与设计决策（接手必读）

1. **架构与线程**：ArkTS UI 线程 ↔ NAPI `libentry.so`（XAP 解析/安装）↔ 常驻宿主 `libwprhost.so`（Mono 根域 + 每局独立子 AppDomain、SDL 线程、日志 tee）。详见 `docs/architecture.md`。
2. **文件桥（UI ↔ 游戏线程）**，均在沙箱 `files/wpr/`（`SB=/data/app/el2/100/base/com.rootrd.wpr/haps/entry/files/wpr`）：
   - `runtime_status.txt`：`STARTING / RUNNING / EXITED / ERROR:<码> <提示>`；native 写 `EXITED` 早于 ArkTS 回 `idle`。
   - `ui_request.json` / `ui_response.json`：`Guide` 消息框/输入框、`MessageBox` → ArkUI 覆盖层（tmp+rename 原子写，游戏线程阻塞轮询带超时）。`UiBridge.cs` ↔ `Index.ets` `pollUiRequest`。
   - `notifications.jsonl`：成就/振动事件（`vibrate` → `@ohos.vibrator`）。`fps.txt`：FNA `Game.Tick()` 每秒写 FPS（`patches/fna-ohos.patch` 的 `INTERNAL_ReportFps`）。
   - `theme.txt`：外观偏好；`Database/achievements.json`：成就；`runtime/.payload_version`：负载戳。
3. **负载版本**：`gen_payload_version.py` 把 `rawfile/wpr_runtime` 文件清单哈希 + `PAYLOAD_LAYOUT=2` 混入 `RUNTIME_PAYLOAD_VERSION`；`RuntimeUnpacker.start()` 发现版本不一致先清空旧 `runtime` 再异步解包（176 文件、4 路并发），`PayloadVersion.ets` 自动生成，**不要手改**。
4. **列表懒加载**：`AppListSource implements IDataSource`；`sdlActive / iconMap / sessionPhase / sizeMap` 带 `@Watch('onListStateChange')` 重载数据源；item key 包含状态字段。改动这些状态时注意同步调 `syncAppSource()`。
5. **主题**：颜色全部走 `$r('app.color.*')`（`resources/base` 浅、`resources/dark` 深）；切换用 `ApplicationContext.setColorMode`。新增颜色必须同时加进两份 `color.json`。
6. **退出/启动互斥**：`launch()` 在 `sessionPhase != 'idle'` 时拒绝并 toast；native 先写 EXITED，ArkTS `finishSessionRelease` 才回 idle，所以自动化「点启动」需重试（`run_soak.py:start_game` 已实现：3 s 内未进入 STARTING/RUNNING 则重试）。这是测试脚本竞态，不是产品 bug。
7. **托管层构建**：5 个 `.csproj` 引用 `../../../fna-src/FNA.Core.csproj`（相对 `managed/Core/<proj>/`）；仓库根 `fna-src` 是 junction（`.gitignore` 忽略），CI 克隆 `8212369/fna@5819209` 并打 `patches/fna-ohos.patch`。
8. **FNA 补丁**：`patches/fna-ohos.patch` 由 `wpr-runtime/fna-src` 工作区 `git diff` 生成（261 行、5 文件，去除 `index` 行），改动 FNA 后须重新生成并 `git apply --reverse --check` 校验。
9. **Windows/Linux 路径**：Git Bash 调 `hdc shell` 用 `MSYS_NO_PATHCONV=1` 以免 `/data/...` 被改写；`scp`/`tar` 走 `ssh ego`。

---

## 6. 已知坑清单（踩过的）

- **裁剪负载**：白名单漏 `System.Device.dll` → 首页启动预检报「缺少组件」；`System.Xml.Serialization.dll`/`System.Xml.Linq.dll` 也需保留（用 `--check-closure` 后在真机启动一次确认）。裁剪项仍可从 git 历史加回。
- **忘记重生成负载版本** → 设备沿用旧 `runtime`（版本相同不重解包）。改 `rawfile/wpr_runtime` 后必跑 `gen_payload_version.py`。
- **升级残留**：已由 `PAYLOAD_LAYOUT=2` + 清旧目录修复；若再改解包布局，递增 `PAYLOAD_LAYOUT`。
- **LazyForEach 陈旧状态**：曾出现退出收尾窗口点「启动」被互斥拒绝；自动化侧重试 + 产品侧 `@Watch` 重载已处理。新增依赖状态时记得加入 key/重载。
- **读取设备文件**：`crash.log` 不存在时设备返回 `/bin/sh: cat: ... No such file`，脚本已把含 `No such file/not found/不存在` 视为无崩溃；自己写脚本注意同样处理。
- **不能写沙箱**：设备 shell 无法写 `files/wpr`，所以 `ui_request.json` 对话框只能在游戏内触发（或真机手动）；UI 验证用 `uitest dumpLayout`。
- **截图**：`snapshot_display` + `hdc file recv` 在本机被安全策略拦截；需要截图时在 DevEco/设备侧手动截。
- **hvigor 构建提示**：`--gcc-toolchain` 与本机 `wmic.exe` 拦截提示属工具链噪音，非错误。
- **`bump_version.py`** 不接受相同/更低 `versionCode`；`BuildInfo.ets` 只在 bump 时刷新，平时不会随提交更新。
- **CI**：`ci.yml` 三 job（unit / docs-and-patches / managed）。本轮只做了本地 `patch --dry-run` 与脚本校验，**没有实际观测 GitHub Actions 运行结果**；首次 push 后请到 Actions 页面确认 managed job（克隆 FNA + 打补丁 + `dotnet build`）是否通过。
- **`soak` 交互耗时**：每轮 `avg_cycle_ms≈8.9 s` 大部分是 `uitest dumpLayout` 交互时间，不是游戏启动耗时（实际启动→RUNNING 约 0.4–1 s）。
- **权限/合规**：只申请 `ohos.permission.VIBRATE`；`patches/` 必须保持 LF；签名证书/Profile/口令永不入仓。

---

## 7. 未决风险与建议

1. **release 包需在最新提交上重新验证**：`19e4ba5` 的原生库（新 `libwprhost.so`）与 `@Watch` 修改只在 debug 包上跑过完整冒烟与长稳；`release` 上次构建是 `8fe4815`（31.62 MB，冒烟 PASS）。发版前用当前 HEAD 重打 release + `smoke_device.py`。
2. **正式 Profile 的 JIT 放行**（F5）：Mono 依赖 `prctl(0x6a6974)` 解锁 JIT；调试 Profile 可放行，正式 Profile 是否放行必须实测，若被拒需要账号侧申请 JIT 能力或评估解释器/AOT 回退（大工程）。
3. **兼容性证据薄**（C1）：只有 1 款商业游戏；「能跑 Bejeweled」不等于覆盖面，新样本优先度应高于 P2 打磨。
4. **CI 未实测**：首次接手建议先看 Actions 结果（特别是 `managed` job 的 FNA 克隆/补丁/构建）。
5. **`BuildInfo.ets` 的 commit 陈旧**（`b8169b9`）：About 页显示的提交不是最新；发版前 bump 或手动刷新。
6. **长稳 longrun 60 分钟**：本轮已启动但未归档；结果文件 `soak_longrun60.json` 出来后按 `docs/soak-report.md` 表格回填，并检查 PSS 斜率是否满足 < 1 MB/min。

---

## 8. 接手第一步（约 30 分钟自检）

```bash
# 1. 设备连通
"C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe" list targets
# 2. 仓库与生成文件
cd /c/Users/Administrator/WorkBuddy/2026-12-23-12-35-19/wpr-publish
git status --short                 # 应为干净
git log --oneline -3               # 应包含 19e4ba5（代码）及后续文档提交
python scripts/gen_payload_version.py --check
python scripts/release/bump_version.py --print   # {"versionName": "0.2.0", "versionCode": 1000200}
# 3. 主机单测（Linux 构建机或 CI）
ssh ego 'cd ~/wpr-g5 2>/dev/null; echo ok'        # 确认免密可用
# 4. 真机冒烟（设备已装包）
HDC="C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe" \
  python scripts/e2e/smoke_device.py
# 5. 看台账与计划
#    ../WPR-完善目标清单.md（进度/逐项说明）、../WPR-HarmonyOS-移植计划书.md §13
```

交接完成标准：第 8 节 5 步全部通过；第 1 节资产位置与第 1.4 节的 SSH/hdc 可达；能独立完成一次 `debug` 构建 + `smoke_device.py` PASS。其余按第 3 节推进并在 `WPR-完善目标清单.md` 回填状态。

---

*本文档随仓库维护；重大批次完成后更新第 0/2/3 节与 `docs/CHANGELOG.md`。*
