# 设备与 GPU / API 覆盖矩阵（D4 / G7）

## 当前设备矩阵

| 设备 | SoC / GPU | GLES | 系统 / API | 形态 | 结果 | 备注 |
|---|---|---|---|---|---|---|
| HUAWEI MatePad Air（2800×1840） | Maleoon 920 | 3.2 | HarmonyOS API 26 | 平板 | ✅ Bejeweled LIVE、testgame、自建压测游戏全部跑通；前后台/退出/长稳见 A1/A2/A4/D6 记录 | 主验证设备 |
| GLES 3.0 设备（如 Adreno/Mali 中端机） | — | 3.0 | API 26 | 手机 | ⏳ 未验证（无设备） | 降级策略见下 |
| 手机（带挖孔） | — | — | API 26 | 手机 | ⏳ 未验证（无设备） | 安全区逻辑见 `docs/architecture.md` 与 D3 说明 |
| 折叠屏 / 2in1 | — | — | API 26 | 2in1 | ⏳ 未验证（无设备） | `deviceTypes` 已声明 phone/tablet/2in1 |

> 受设备条件限制，第二款不同 GPU（GLES 3.0）与手机/折叠屏/2in1 的实测尚未完成；验收所需信息在下表给出，取得设备后按步骤执行即可回填。

## 跨 GPU / GLES 版本兼容策略（D4）

1. **上下文创建失败**：`libSDL2` OHOS 后端在 XComponent 的 EGL 初始化失败时返回错误，`SdlModule` 把失败原因映射为 `E_GLES_UNSUPPORTED`，首页顶部提示「设备图形能力不足（需要 GLES 3.0+，推荐 3.2）」并附 `game.log` 中 EGL 错误码，而不是黑屏。
2. **GLES 3.0 最低要求**：FNA3D OpenGL 驱动在 3.0 上降级：浮点 RT → `Color`；MSAA 不可用 → 0 采样；无 PBO → 同步上传。每项降级写一条 `[FNA3D]` 日志便于归因。
3. **驱动差异规避**：
   - Maleoon：使用 `SDL_OHOS_GetSurfaceSize` 的物理像素做 aspect-fit，避免 `glViewport` 与 surface 尺寸不一致导致的花屏；
   - 退出期保留 GL 函数表与互斥量（`patches/fna3d-ohos.patch`），避免不同驱动在 `Finalizer` 线程析构纹理时崩溃；
   - 所有跨线程 GL 命令走 `ForceToMainThread` + 超时，避免驱动在后台回收表面时卡死。
4. **验证步骤（第二台设备）**：安装 release 包 → 导入 Bejeweled 与 `testgame` → 各启动 3 次并退出 → 检查 `runtime_status.txt`、`game.log` 中是否有 `[FNA3D]` 降级/错误、`crash.log` 是否为空；记录 GPU 型号与 GLES 版本到上表。
5. **GL 错误归因**：`game.log` 中 `GL error` 行、`crash.log` 中模块偏移 backtrace（`libFNA3D.so + 0x...`）可直接定位到驱动或补丁。

## API 版本策略（G7）

- 当前 `compatibleSdkVersion` / `targetSdkVersion` 均为 **26.0.0**（`hap/build-profile.json5`），仅 API 26 设备可安装。
- 使用的 API 特性：ArkTS `@ohos.file.picker` / `@ohos.zlib.compressFile` / `@ohos.file.statvfs` / `@ohos.arkui.UIContext` 与 `BuilderNode`（XComponent 嵌入）、NAPI、`@ohos.multimodalInput.pointer`、`@ohos.window` 全屏/系统栏，以及 SDK 26 的 native 库（`libSDL2.so` 的 OHOS 后端）。
- **最低版本策略**：v1.0 前保持 API 26 单一基线（与当前验证环境一致）。若后续下探到 API 20–24：
  1. 将 `compatibleSdkVersion` 降至目标版本，`targetSdkVersion` 保持 26；
  2. 对 `getContext()` 弃用点、`zlib.compressFile`（API 12+）、`statvfs`（API 10+）、`BuilderNode`（API 11+）等逐一确认可用版本；
  3. 在目标版本设备/模拟器上执行 `tests`/`scripts/e2e/smoke_device.py` 与 Bejeweled 冒烟；
  4. 在 CI 中增加对应 SDK 的 `hvigorw` 构建矩阵（若提供 SDK）。
- 当前明确**未验证**：API 20–24、x86_64/32 位 ARM、手机/折叠屏/2in1 形态（见上表）。
