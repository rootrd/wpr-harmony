# 渲染覆盖回放（C4：FNA3D / FNA 渲染覆盖面）

> 现状：商业样本仅 Bejeweled LIVE（SpriteBatch 2D + 基本 RenderTarget）完成真机验证；下表的回放用例覆盖 C4 要求的全部渲染路径，需在设备上用自建 XNA 回放游戏（RenderProbe）逐项确认并附日志。

## 回放用例矩阵

| 用例 | 覆盖的 FNA/FNA3D 路径 | 期望（GLES 3.2） | GLES 3.0 降级策略 | 状态 |
|---|---|---|---|---|
| R1 SpriteBatch 批量绘制（含旋转/缩放/混合模式） | `SpriteBatch` → `OPENGL_DrawPrimitives` | 全部正确、无 GL 错误 | 同左 | ✅ Bejeweled 图标/棋盘/文字已覆盖 |
| R2 RenderTarget2D `Color`，随后作为纹理采样 | FBO + `OPENGL_SetRenderTarget` | 画面一致无翻转 | 同左 | ✅ Bejeweled 主菜单已覆盖 |
| R3 RenderTarget2D `HalfVector4`（浮点 RT） | `GL_HALF_FLOAT_OES` / EXT_color_buffer_half_float | 正确 | 不支持时回退 `Color` 并写日志（`[FNA3D] half float RT unsupported`） | ⏳ 待回放 |
| R4 RenderTarget2D `Depth24Stencil8` / Depth 专用 | 深度模板附件 | 正确 | 无深度附件时退化为 Color+Depth | ⏳ 待回放 |
| R5 MSAA（`PreferMultiSampling` / `MultiSampleCount`） | `glRenderbufferStorageMultisample` + blit | 正确 | GLES 3.0 不支持 multisample FBO 时静默降为 0 采样 | ⏳ 待回放 |
| R6 DrawUserPrimitives（TriangleList/Strip、LineList、顶点色） | `OPENGL_DrawUserPrimitives` | 正确 | 同左 | ⏳ 待回放 |
| R7 BasicEffect（顶点色/纹理/雾/光照开关） | MojoShader 生成的 GLSL ES | 正确 | 同左 | ⏳ 待回放 |
| R8 SkinnedEffect / 3D Model（含 IndexBuffer、深度测试） | 骨骼常量 + 蒙皮 | 正确 | 同左 | ⏳ 待回放 |
| R9 自定义 Effect（fx 字节码 → MojoShader 编译） | `Effect` 编译缓存 | 正确、二次启动零重编 | 编译失败时输出 `E_GAME_EXCEPTION` 并记 `game.log` | ⏳ 待回放 |
| R10 大纹理 4096×4096（RGBA） | `glTexImage2D` 上限探测 | 正确 | 超过 `GL_MAX_TEXTURE_SIZE` 时报 `E_GLES_UNSUPPORTED` 明确提示 | ⏳ 待回放 |
| R11 着色器缓存复用 | 见下「着色器缓存」 | 二次启动无重编耗时 | 同左 | ⏳ 待回放 |

## HiDef / Reach 能力探测与降级

- FNA 根据 `GraphicsProfile` 选择 HiDef 或 Reach；OHOS 上由 FNA3D OpenGL 驱动按 GLES 3.2 / 3.0 能力探测浮点 RT、MSAA、`GL_MAX_TEXTURE_SIZE` 等。
- 设备能力不足时，**不允许黑屏**：FNA3D 应在 `OPENGL_CreateDevice` 或资源创建处记录明确原因，宿主把 `E_GLES_UNSUPPORTED` 写入 `runtime_status.txt`，ArkUI 顶部提示「设备图形能力不足」；游戏侧以 Reach 能力继续运行（若游戏不强制 HiDef）。
- 相关补丁：`patches/fna3d-ohos.patch`（aspect-fit、faux backbuffer 重建、退出保护）、`patches/fna-ohos.patch`（FNA3D_OHOS 适配与方向切换）。

## 着色器编译缓存

FFmpeg 风格的「按内容哈希缓存」策略适用于 MojoShader：FNA3D 以 effect 字节码的哈希为键，将编译后的 GLSL ES 源码/程序缓存到沙箱 `files/wpr/shader_cache/<hash>.glsl`，下次启动命中缓存跳过 MojoShader 词法/语法/GLSL 翻译。验收：首启记录 `mojoshader compile` 次数 N，二次启动为 0（`game.log` 对比）；缓存损坏时自动回退重编。

> 说明：着色器缓存与 R3–R11 的具体回放证据需要设备实测后回填本表；渲染探针用例的期望值与降级路径已在 `patches/fna3d-ohos.patch` 与宿主错误码中约定。
