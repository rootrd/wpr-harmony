import {
  hideTextInput,
  requestPermission,
  setOrientation,
  setTitle,
  setWindowStyle,
  shouldMinimizeOnFocusLoss,
  showTextInput,
  showTextInputKeyboard,
  setPointer
} from './ResponseNative'

import {
  setWindowId,
  setResourceManager,
  nativePause,
  nativeResume,
  onNativeFocusChanged,
  nativeSendQuit,
  nativeRequestQuit,
  nativeRunningThreads,
  nativeReleaseSession,
  onNativeKeyDown,
  onNativeTextInput,
  setScreenResolution
} from './InvokeNative'

import pointer from '@ohos.multimodalInput.pointer'
import sdl from 'libSDL2.so'
import { notifyShowTextInputKeyboard } from './TextInputBridge'
import common from '@ohos.app.ability.common'
import window from '@ohos.window'
import { BusinessError } from '@ohos.base'
import { Context } from '@ohos.abilityAccessCtrl'
import image from '@ohos.multimedia.image'

import {
  getNodeByWindowId,
  addRootNode,
  addChildNode,
  removeChildNode,
  resizeNode,
  adjustNodeZOrder,
  setNodeVisibility,
  getNodeRect,
  getObject,
  raiseNode,
  lowerNode,
  moveNode,
  reParentNode,
  setNodeBorderColor,
  setNodeBorderWidth,
  setNodeParams,
  getXcomponentId
} from './adapter_c/utils/AdapterTs'
import { UIContext } from '@ohos.arkui.UIContext'
import { ViewNodeController, NodeParams } from './adapter_c/common/Node';
import {
  XComponentModel
} from './adapter_c/common/ComponentModel'

// 改编自 ohosdc（F:\DeadCells\ohosdc\app\entry\src\main\ets\service\SdlModule.ets）。
// 生命周期状态机 + NapiCallback 适配器原样保留；唯一差异是 sdlAppEntry 的启动目标：
//   DC:    sdl.sdlAppEntry("libentry.so", "deadcells_main")
//   本工程: sdl.sdlAppEntry("libStardewOhos.so", "sdhos_main")
//   —— SDL2 OHOS 后端在自己的游戏线程里 dlopen(gameLib) + dlsym(entry) 后以
//      SDL_main 形式调用（见 SDL2 src/core/ohos/SDL_ohosthreadsafe.cpp OHOS_RunMain）。
// G3 骨架阶段 NativeAOT 库只有 sdhos_ping 导出，真实 sdhos_main 尚未导出，
// 因此启动目标先用 sdhos_ping 做整链冒烟（打包→dlopen→dlsym→调用），见 startSdlGame()。

let sdlPageContext: common.UIAbilityContext

export interface NapiCallback {
  getNodeByWindowId(windowId: number): ViewNodeController | undefined

  addChildNode(nodeControllerParent: ViewNodeController, nodeParams?: NodeParams): ViewNodeController

  removeChildNode(nodeControllerChild: ViewNodeController): void

  resizeNode(nodeController: ViewNodeController, width: string, height: string): void

  adjustNodeZOrder(nodeController: ViewNodeController, zIndex: number): void

  setNodeVisibility(nodeController: ViewNodeController, visibility: number): void

  getNodeRect(nodeController: ViewNodeController): number[]

  moveNode(nodeController: ViewNodeController, position_x: Length, position_y: Length): void

  raiseNode(nodeController: ViewNodeController): void

  lowerNode(nodeController: ViewNodeController): void

  reParentNode(nodeControllerParentNew: ViewNodeController, nodeControllerChild: ViewNodeController): void

  setNodeBorderColor(node: ViewNodeController, borderColor: string): ViewNodeController

  setNodeBorderWidth(node: ViewNodeController, borderWidth: Length): void

  setNodeParams(node: ViewNodeController, nodeParams: NodeParams): ViewNodeController

  setTitle(title: string): void

  setWindowStyle(fullscree: boolean): void

  setOrientation(w: number, h: number, resizable: number, hint: string): void

  shouldMinimizeOnFocusLoss(): void

  showTextInput(x: number, y: number, w: number, h: number): void

  hideTextInput(): void

  // SDL 的 OHOS_TS_ShowTextInputKeyboard 实际调用的名字（DC 原版命名，与 showTextInputKeyboard 并存）
  showTextInput2(isshow: boolean): void

  requestPermission(permission: string): void

  setPointer(cursorID: number): void

  setCustomCursorandCreate(pixelmapCreated: image.PixelMap, focusX: number, focusY: number): void
}

let customCursorWindowId: number = -1

export class ArkNapiCallback implements NapiCallback {
  getNodeByWindowId(windowId: number) {
    return getNodeByWindowId(windowId);
  }

  addChildNode(nodeControllerParent: ViewNodeController, nodeParams?: NodeParams) {
    return addChildNode(nodeControllerParent, nodeParams)
  }

  removeChildNode(nodeControllerChild: ViewNodeController) {
    removeChildNode(nodeControllerChild);
  }

  resizeNode(nodeController: ViewNodeController, width: string, height: string) {
    resizeNode(nodeController, width, height)
  }

  adjustNodeZOrder(nodeController: ViewNodeController, zIndex: number) {
    adjustNodeZOrder(nodeController, zIndex)
  }

  setNodeVisibility(nodeController: ViewNodeController, visibility: number) {
    setNodeVisibility(nodeController, visibility)
  }

  getNodeRect(nodeController: ViewNodeController) {
    return getNodeRect(nodeController)
  }

  moveNode(nodeController: ViewNodeController, position_x: Length, position_y: Length) {
    moveNode(nodeController, position_x, position_y)
  }

  getXcomponentId(nodeController: ViewNodeController) {
    return getXcomponentId(nodeController)
  }

  raiseNode(nodeController: ViewNodeController) {
    raiseNode(nodeController)
  }

  lowerNode(nodeController: ViewNodeController) {
    lowerNode(nodeController)
  }

  reParentNode(nodeControllerParentNew: ViewNodeController, nodeControllerChild: ViewNodeController) {
    reParentNode(nodeControllerParentNew, nodeControllerChild)
  }

  setNodeBorderColor(node: ViewNodeController, borderColor: string): ViewNodeController {
    return setNodeBorderColor(node, borderColor)
  }

  setNodeBorderWidth(node: ViewNodeController, borderWidth: Length) {
    setNodeBorderWidth(node, borderWidth)
  }

  setNodeParams(node: ViewNodeController, nodeParams: NodeParams) {
    return setNodeParams(node, nodeParams)
  }

  setCustomCursorandCreate(pixelmapCreated: image.PixelMap, focusX: number, focusY: number) {
    const releaseLocal = () => {
      try { pixelmapCreated.release() } catch (e) { /* already released */ }
    }
    window.getLastWindow(sdlPageContext, (error: BusinessError, windowClass: window.Window) => {
      if (error.code) {
        console.error('Failed to obtain the top window. Cause: ' + JSON.stringify(error))
        releaseLocal()
        return
      }
      let windowId = windowClass.getWindowProperties().id
      if (windowId < 0) {
        console.log(`Invalid windowId`)
        releaseLocal()
        return
      }
      customCursorWindowId = windowId
      try {
        pointer.setCustomCursor(windowId, pixelmapCreated, focusX, focusY).then(() => {
          console.log(`Successfully set custom pointer`)
        }).catch((e: BusinessError) => {
          console.log(`Failed to set the custom pointer: ${JSON.stringify(e)}`)
        }).finally(() => {
          // MMI server duplicates the cursor buffer on its side once setCustomCursor resolves;
          // release our PixelMap so its 4KB ashmem fd/mapping is not leaked per session.
          releaseLocal()
        })
      } catch (error) {
        console.log(`Failed to set the custom pointer, error=${JSON.stringify(error)}`)
        releaseLocal()
      }
    })
  }

  setPointer(cursorID: number) {
    const SDL_SYSTEM_CURSOR_NONE = -1
    const SDL_SYSTEM_CURSOR_ARROW = 0
    const SDL_SYSTEM_CURSOR_IBEAM = 1
    const SDL_SYSTEM_CURSOR_WAIT = 2
    const SDL_SYSTEM_CURSOR_CROSSHAIR = 3
    const SDL_SYSTEM_CURSOR_WAITARROW = 4
    const SDL_SYSTEM_CURSOR_SIZENWSE = 5
    const SDL_SYSTEM_CURSOR_SIZENESW = 6
    const SDL_SYSTEM_CURSOR_SIZEWE = 7
    const SDL_SYSTEM_CURSOR_SIZENS = 8
    const SDL_SYSTEM_CURSOR_SIZEALL = 9
    const SDL_SYSTEM_CURSOR_NO = 10
    const SDL_SYSTEM_CURSOR_HAND = 11

    let cursor_type = 0

    switch (cursorID) {
      case SDL_SYSTEM_CURSOR_ARROW:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_IBEAM:
        cursor_type = pointer.PointerStyle.TEXT_CURSOR
        break
      case SDL_SYSTEM_CURSOR_WAIT:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_CROSSHAIR:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_WAITARROW:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_SIZENWSE:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_SIZENESW:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_SIZEWE:
        cursor_type = pointer.PointerStyle.HORIZONTAL_TEXT_CURSOR
        break
      case SDL_SYSTEM_CURSOR_SIZENS:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_SIZEALL:
        cursor_type = pointer.PointerStyle.HAND_GRABBING
        break
      case SDL_SYSTEM_CURSOR_NO:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
      case SDL_SYSTEM_CURSOR_HAND:
        cursor_type = pointer.PointerStyle.HAND_OPEN
        break
      default:
        cursor_type = pointer.PointerStyle.DEFAULT
        break
    }

    window.getLastWindow(sdlPageContext, (error: BusinessError, windowClass: window.Window) => {
      if (error.code) {
        console.error('Failed to obtain the top window. Cause: ' + JSON.stringify(error))
        return
      }
      let windowId = windowClass.getWindowProperties().id
      if (windowId < 0) {
        console.log(`Invalid windowId`)
        return
      }

      try {
        pointer.setPointerStyle(windowId, cursor_type).then(() => {
          console.log(`Successfully set mouse pointer style`)
        })
      } catch (error) {
        console.log(`Failed to set the pointer style, error=${JSON.stringify(error)}`)
      }
    })
  }

  showTextInputKeyboard(isshow: boolean): void {
    // 兼容路径（SDL 里另一个调用点用这个名字）
    notifyShowTextInputKeyboard(isshow)
  }

  // SDL 侧 OHOS_TS_ShowTextInputKeyboard 调用的**就是这个名字**（DC 原版命名）。
  // 之前只实现 showTextInputKeyboard → napi_get_named_property 取到 undefined → 回调静默丢失，
  // 这就是真机"点输入框不弹键盘"的直接原因。
  // 星露谷每帧刷新 Subscriber，状态会在 400ms 级抖动 → 弹快、收慢（500ms 去抖）。
  private imeShown: boolean = false
  private imeTimer: number = -1

  showTextInput2(isshow: boolean): void {
    if (this.imeTimer >= 0) {
      clearTimeout(this.imeTimer)
      this.imeTimer = -1
    }
    if (isshow === this.imeShown) {
      return
    }
    if (isshow) {
      this.imeShown = true
      notifyShowTextInputKeyboard(true)
    } else {
      this.imeTimer = setTimeout(() => {
        this.imeShown = false
        notifyShowTextInputKeyboard(false)
        this.imeTimer = -1
      }, 500)
    }
  }

  setTitle(title: string): void {
    setTitle(title)
  }

  setWindowStyle(fullscree: boolean): void {

  }

  setOrientation(w: number, h: number, resizable: number, hint: string) {
    setOrientation(sdlPageContext, w, h, resizable, hint)
  }

  shouldMinimizeOnFocusLoss(): void {
    shouldMinimizeOnFocusLoss()
  }

  showTextInput(x: number, y: number, w: number, h: number): void {
    showTextInput(x, y, w, h)
  }

  hideTextInput(): void {
    hideTextInput()
  }

  requestPermission(permission: string) {
    requestPermission(sdlPageContext, permission)
  }

  nAPISetWindowResize(x: number, y: number, w: number, h: number): void {

  }
}

let callbackRef: NapiCallback = new ArkNapiCallback()

enum NativeState {
  INIT,
  RESUMED,
  PAUSED
}

// A2: explicit INIT state and idempotent pause/resume transitions. The original
// state machine left RESUMED without calling nativeResume(), so once paused the
// SDL game thread stayed blocked forever on g_ohosResumeSem.
let currentNativeState: NativeState = NativeState.INIT
let nextNativeState: NativeState = NativeState.INIT
let isResumedCalled: boolean = true

function handleNativeState(): void {
  if (nextNativeState == currentNativeState) {
    return
  }

  if (nextNativeState == NativeState.INIT) {
    currentNativeState = nextNativeState
    return
  }

  if (nextNativeState == NativeState.PAUSED) {
    nativePause()
    currentNativeState = nextNativeState
    return
  }

  if (nextNativeState == NativeState.RESUMED) {
    nativeResume()
    currentNativeState = nextNativeState
    return
  }
}

function resumeNativeThread(): void {
  if (nextNativeState == NativeState.RESUMED) {
    return
  }
  nextNativeState = NativeState.RESUMED
  isResumedCalled = true
  handleNativeState()
}

function pauseNativeThread(): void {
  if (nextNativeState == NativeState.PAUSED) {
    return
  }
  nextNativeState = NativeState.PAUSED
  isResumedCalled = false
  handleNativeState()
}

export function notifySdlPageShow(): void {
  resumeNativeThread()
}

export function notifySdlPageHide(): void {
  pauseNativeThread()
}

// A2: a background/quit request must wake a paused SDL thread before pushing
// SDL_QUIT, otherwise the game loop never drains the quit event and teardown hangs.
export function wakeSdlFromPause(): void {
  resumeNativeThread()
}

// 壳层把游戏库与入口交给 SDL：WPR 由 libwprhost.so 的 wpr_sdl_main 在 SDL 线程上
// 初始化 Mono 并进入 WPR.ApplicationLaunch.Start；索引页按 launch.cfg 传入的入口运行。
export function notifySdlAboutToAppear(resourceMannagerContext: Context, windowId: number,
    gameLib: string = 'libwprhost.so', gameEntry: string = 'wpr_sdl_main'): void {
  sdlPageContext = resourceMannagerContext as common.UIAbilityContext;
  setResourceManager(resourceMannagerContext)
  setWindowId(windowId)
  setScreenResolution()
  // WPR: 游戏入口 wpr_sdl_main 自己在 libwprhost.so 内初始化 Mono 并运行 WPR
  sdl.init(callbackRef)
  // SDL 只向"有键盘焦点"的窗口派发键盘事件（事件 windowID 取自 keyboard->focus）；
  // fork 的 OnFocusEvent 是空实现 → 必须主动送一次 FOCUS_GAINED，否则虚拟手柄/键盘全部无效
  // 注意：fork 的 OHOS_OnNativeFocusChanged 会解引用 _this->windows，窗口未创建时调用会 SIGSEGV！
  // 因此焦点在窗口就绪后由壳层（Index.ets）延迟补发，这里不调。
  sdl.sdlAppEntry(gameLib, gameEntry)
}

export function notifySdlAboutToDisappear() {
  requestSdlQuit()
}

// A4: non-blocking session teardown protocol.
//   requestSdlQuit()      -> wake paused SDL thread, push SDL_QUIT (never blocks ArkUI thread)
//   sdlRunningThreads()   -> count of game main threads still running
//   releaseSdlSession()   -> once threads == 0: join handles, release tsfn/ref (idempotent)
export function requestSdlQuit(): void {
  wakeSdlFromPause()
  nativeRequestQuit()
}

export function sdlRunningThreads(): number {
  try {
    return nativeRunningThreads()
  } catch (err) {
    return -1
  }
}

// Restore the default system pointer after a game used a custom cursor, so the
// cursor neither lingers on the library UI nor pins its window-side buffer.
export function resetSdlCustomCursor(): void {
  const wid = customCursorWindowId
  customCursorWindowId = -1
  if (wid < 0) {
    return
  }
  try {
    pointer.setPointerStyle(wid, pointer.PointerStyle.DEFAULT).catch(() => {})
  } catch (e) {
  }
}

export function releaseSdlSession(): boolean {
  resetSdlCustomCursor()
  try {
    const ok = nativeReleaseSession()
    // Each new session gets fresh SDL pause/resume semaphores; reset our state.
    currentNativeState = NativeState.INIT
    nextNativeState = NativeState.INIT
    isResumedCalled = true
    return ok
  } catch (err) {
    return false
  }
}

export function notifySdlKeyDown(keyCode: number) {
  onNativeKeyDown(keyCode)
}

export function notifySdlTextInput(count: number, textcontent: string) {
  onNativeTextInput(count, textcontent)
}
