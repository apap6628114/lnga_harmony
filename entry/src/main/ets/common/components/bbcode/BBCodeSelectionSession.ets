/**
 * 正文文本选区会话登记表 —— 跨节点选区的集中清理通道。
 *
 * 背景：`BBCodeContentView` 通过 API 26 的 `SelectionContainer` 提供跨 `Text` 长按选区。
 * 选区由系统持有，但 API 26 默认 `TextSelectionClearPolicy.KEEP_SELECTED_TEXT_ON_EXTERNAL_TOUCH`，
 * 滚动、离页、列表复用后选区可能残留；且选区可能属于任意楼层，组件内自查覆盖不到。
 * 本模块仿照 `ImageAnalyzerSession` 提供跨组件的取消通道：
 *
 *  - 选区开始时登记一段会话，选区结束或组件销毁时注销；
 *  - 宿主列表手动滚动走 {@link dismissTextSelectionForScrollSource}（只清手动滚动；拖选区手柄
 *    到边缘触发的自动滚动必须保留选区），离页 / 切换 / 复用调用 {@link dismissContentSelections}；
 *    正文内图片 / 链接 / 折叠等动作由组件直接调用 {@link dismissTextSelections} 收口；
 *  - 图片识图选区与文本选区互斥：文本选区建立时收掉识图，识图建立时收掉文本选区。
 *
 * 纯数据、无 UI；进程内生命周期（不跨进程、不落盘）。句柄 0 表示无效句柄。
 */

import { dismissAnalyzerSessions } from '../../media/ImageAnalyzerSession'

/** 文本选区会话项：清理回调 + 注销句柄。 */
class TextSelectionSessionEntry {
  /** 注销句柄。 */
  token: number
  /** 清理回调（由选区归属的正文组件提供，清除系统选区并复位自身标记）。 */
  dismiss: () => void

  /**
   * 创建会话项。
   *
   * @param token 注销句柄
   * @param dismiss 清理回调
   */
  constructor(token: number, dismiss: () => void) {
    this.token = token
    this.dismiss = dismiss
  }
}

/** 当前存活的文本选区会话（正常同时只有 0 / 1 个：同一时刻只有一处文本选区）。 */
let sessions: TextSelectionSessionEntry[] = []

/** 下一个会话句柄（从 1 起，0 留作"无句柄"）。 */
let nextToken: number = 1

/**
 * 登记一个"文本选区可能存活"的会话。
 *
 * @param dismiss 清理回调：清除该组件的系统选区并注销自身
 * @returns 会话句柄，供 {@link unregisterTextSelectionSession} 注销
 */
export function registerTextSelectionSession(dismiss: () => void): number {
  const token: number = nextToken
  nextToken++
  sessions.push(new TextSelectionSessionEntry(token, dismiss))
  return token
}

/**
 * 注销文本选区会话（选区已自行结束，或归属组件即将销毁）。
 *
 * @param token 会话句柄；传 0 或已注销的句柄均为无操作
 */
export function unregisterTextSelectionSession(token: number): void {
  for (let i: number = 0; i < sessions.length; i++) {
    if (sessions[i].token === token) {
      sessions.splice(i, 1)
      return
    }
  }
}

/**
 * 当前是否存在存活的文本选区会话。
 *
 * 用于在触摸按下时判断"按到别处是否应清掉已有选区"：已有选区可能属于别的正文组件。
 *
 * @returns 是否存在存活的文本选区会话
 */
export function hasActiveTextSelection(): boolean {
  return sessions.length > 0
}

/**
 * 拆除全部文本选区会话。
 *
 * 先把登记表整体换成空表、再逐个回调：回调内部会注销自己，换表之后注销即无操作，
 * 因此不存在"边遍历边改表"的时序问题；回调里若又登记了新会话也不会被本次拆除吞掉。
 */
export function dismissTextSelections(): void {
  if (sessions.length === 0) {
    return
  }
  const pending: TextSelectionSessionEntry[] = sessions
  sessions = []
  for (let i: number = 0; i < pending.length; i++) {
    pending[i].dismiss()
  }
}

/**
 * 同时拆除文本选区与图片识图选区。
 *
 * 宿主离页 / 切换 / 复用（以及需要同时清理两类选区的兜底入口）：两类选区互斥、
 * 均不应跨交互存活，调用方一次收口即可。正文内动作只需清文本选区；手动滚动清文本选区请改用
 * {@link dismissTextSelectionForScrollSource}，避免打断选区拖到边缘时的自动滚动。
 */
export function dismissContentSelections(): void {
  dismissTextSelections()
  dismissAnalyzerSessions()
}

/**
 * 判断一次滚动是否属于"用户主动滚动"、应清理文本选区。
 *
 * ArkUI 的 `SelectionContainer` 在拖动选区手柄到视口边缘时，会通过父滚动容器的热区自动滚动
 * `ScrollablePattern::HandleOnDragStatusCallback` → `UpdateCurrentOffset(offset, SCROLL_FROM_AXIS)`
 * → 暴露为 `ScrollSource.OTHER_USER_INPUT`。自动滚动期间必须保留文本选区，否则滚动第一帧就会
 * 把选区清掉，表现为"到边界取消、无法跨屏继续选"。
 *
 * 因此只有用户直接拖拽 / 惯性滚动 / 滚动条拖动才清文本选区；自动滚动（`OTHER_USER_INPUT`）与
 * 程序化滚动（`SCROLLER*`）交给离页 / 切换 / 动作等入口清理，不在这里打断选区。
 *
 * 已知限制：`OTHER_USER_INPUT` 同时包含鼠标滚轮 / 键盘等用户输入（SDK 枚举语义），因此外接键鼠
 * 滚动不会清文本选区；这是为保住选区自动滚动而接受的取舍（见指南 §4）。
 *
 * @param source 当前滚动来源
 * @returns 是否应清理文本选区
 */
export function shouldDismissTextSelectionOnScroll(source: ScrollSource): boolean {
  return source === ScrollSource.DRAG || source === ScrollSource.FLING ||
    source === ScrollSource.SCROLL_BAR || source === ScrollSource.SCROLL_BAR_FLING
}

/**
 * 滚动开始时按来源清理文本选区（手动滚动清、选区自动滚动不清）。
 *
 * @param source 当前滚动来源
 */
export function dismissTextSelectionForScrollSource(source: ScrollSource): void {
  if (shouldDismissTextSelectionOnScroll(source)) {
    dismissTextSelections()
  }
}
