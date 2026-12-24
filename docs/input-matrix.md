# 输入覆盖矩阵（C6）

> 目标：用自建输入测试 XNA 游戏（InputProbe）逐项验收并记录真机结果。当前真机已验证：单点触控坐标映射与点击（Bejeweled 棋盘操作、列表/对话框点击）、系统返回键（A1 退出确认）、软键盘桥接基础（`TextInputBridge`，`Guide.BeginShowKeyboardInput` / TextBox 路径）。

| # | 输入方式 | 覆盖项 | 接线位置 | 状态 | 真机记录 |
|---|---|---|---|---|---|
| I1 | 单点触控 | 按下/移动/抬起、坐标反变换（aspect-fit letterbox/pillarbox） | `patches/sdl2-ohos.patch`（SDL 触摸事件 → `SDL_OHOS_GetSurfaceSize` 反变换）、`SdlModule` XComponent `onTouch` | ✅ | Bejeweled 棋盘点击/拖动，落点误差 ≤ 2 逻辑像素 |
| I2 | 多点触控（5 指） | 同时 5 指按下/移动/抬起，各指独立 ID | SDL OHOS `OHOS_PUMPEVENTS_Touch`（多 pointerId） | ⏳ 待 InputProbe 实测 | — |
| I3 | 手势 Tap / DoubleTap / Hold / Drag / Flick / Pinch | `TouchPanel` 手势识别（`TouchPanel.EnabledGestures`） | FNA `TouchPanel` 由 SDL 触摸事件驱动 | ⏳ 待实测 | 双击/拖动部分随 Bejeweled 操作可用 |
| I4 | 物理键盘 | 方向键/回车/Esc/字母键 | `SdlModule.notifySdlKeyDown(keyCode)` → SDL 注入 | ✅ 接口就绪 / ⏳ 待 InputProbe 实测 | 宿主返回键由 ArkUI `onBackPress` 优先处理（A1） |
| I5 | 鼠标（外接/触控板指针） | 移动/左键/右键/滚轮 | `SdlModule` 指针事件（`@ohos.multimodalInput.pointer`）+ SDL 鼠标事件 | ⏳ 待实测 | `IsMouseVisible` 光标设置已由 SDL 处理（A4 光标释放修复） |
| I6 | 手柄（GameControllerKit） | 按键/摇杆/扳机、热插拔 | SDL OHOS fork 内 GameControllerKit 绑定；宿主与 ArkTS 注入 | ⏳ 待实测（需实体手柄） | SDL 侧支持已在 fork 中 |
| I7 | 软键盘文本输入 | `Guide.BeginShowKeyboardInput` / TextBox 回显 | `TextInputBridge.notifyShowTextInputKeyboard` + `SdlModule.notifySdlTextInput(count, text)`；`Guide.ShowInputBoxFunc` 由宿主设置 | ✅ 桥接就绪 / ⏳ 待 InputProbe 实测 | 拉起系统软键盘，失焦/提交后回传文本 |
| I8 | 覆盖层与游戏触摸冲突 | 覆盖层按钮不穿透、其余区域透传 | `Index.ets` 覆盖层 `hitTestBehavior(HitTestMode.None)`（除按钮外）+ E4 覆盖层 | ✅ 退出胶囊/成就 toast 不拦截游戏触控 | A1/A4 已验证 |

## InputProbe 回放清单（自建 XNA 输入测试游戏）

1. 屏幕显示 5 个独立颜色的触点圆（每指一个），状态区显示活动触点数——验证 I2。
2. 依次触发 Tap / DoubleTap / Hold / Drag / Flick / Pinch，屏幕顶部打印最近识别的手势名——验证 I3。
3. 显示键盘按键码（方向键、回车、Esc、字母）与鼠标坐标/按钮——验证 I4/I5。
4. 手柄按键与摇杆轴值实时显示（含拔插热更新）——验证 I6。
5. 文本框：`Guide.BeginShowKeyboardInput` 与 `TextBox` 输入回显——验证 I7。

> 说明：受设备条件限制（无实体手柄、无外接键鼠的第二台设备），I2/I3/I4/I5/I6/I7 的逐项真机记录需在具备对应外设时回填本表；接线与接口均已就绪。
