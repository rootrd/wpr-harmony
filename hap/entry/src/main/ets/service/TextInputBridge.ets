// 软键盘桥：SDL/游戏请求文本输入时，由页面里的隐藏 TextInput 弹出系统输入法，
// 并把编辑差量（新增的字符 / 退格次数）转发回 SDL。
// 背景：SDL OHOS 后端的 showTextInputKeyboard/showTextInput/hideTextInput 三个回调
// 在外壳里原本是空实现 → 星露谷"新建人物"页点名字框不弹键盘（真机用户反馈）。
// 注意：ArkTS 不允许给接口传对象字面量，所以这里用类。
export class TextInputHandler {
  show: () => void = () => {}
  hide: () => void = () => {}
}

let handler: TextInputHandler | null = null

export function registerTextInputHandler(h: TextInputHandler | null): void {
  handler = h
}

export function notifyShowTextInputKeyboard(isshow: boolean): void {
  if (handler === null) {
    return
  }
  if (isshow) {
    handler.show()
  } else {
    handler.hide()
  }
}
