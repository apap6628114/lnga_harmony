import { ComponentContent } from '@kit.ArkUI'
import { LevelOrder } from '@ohos.promptAction'
import { UIContext } from '@ohos.arkui.UIContext'
import { ToastOverlayParam, toastOverlayWrappedBuilder } from './ToastOverlay'
import { KEY_NAV_BAR_HEIGHT } from '../constants/AppStorageKeys'
import { AppColors, TOAST_BOTTOM_MARGIN } from '../constants/Constants'
import { DOMAIN_UI, formatError, Logger } from '../utils/Logger'

const logger = new Logger(DOMAIN_UI, 'ToastManager')

@Observed
export class ToastState {
  message: string = ''
  visible: boolean = false
  /** 动作按钮文案；为空表示纯文本 Toast。 */
  actionText: string = ''
  /** 动作按钮点击回调；点击后立即隐藏并清空，防止重复触发。 */
  onAction: (() => void) | null = null
}

export class ToastManager {
  state: ToastState = new ToastState()

  /** 纯文本 Toast 的展示时长。 */
  private readonly plainDurationMs: number = 2500
  /** 带动作按钮 Toast 的展示时长（回复成功场景给用户留出点击窗口）。 */
  private readonly actionDurationMs: number = 4000
  private uiContext: UIContext | null = null
  private content: ComponentContent<ToastOverlayParam> | null = null
  private toastId: number | null = null
  private timer: number = -1
  private showToken: number = 0
  private pending: boolean = false

  attachUIContext(uiContext: UIContext): void {
    if (this.uiContext !== null && this.uiContext !== uiContext) this.closeToast()
    this.uiContext = uiContext
    if (this.pending) this.present(uiContext)
  }

  show(msg: string): void {
    this.showImpl(msg, '', null)
  }

  showAction(msg: string, actionText: string, onAction: () => void): void {
    this.showImpl(msg, actionText, onAction)
  }

  hideAction(): void {
    this.closeToast()
  }

  private showImpl(msg: string, actionText: string, onAction: (() => void) | null): void {
    this.closeToast()
    this.state.message = msg
    this.state.actionText = actionText
    this.state.onAction = onAction
    if (this.uiContext === null) {
      this.pending = true
      return
    }
    this.present(this.uiContext)
  }

  /** 纯文本走系统 Toast。操作气泡使用默认不处理返回事件的 OverlayManager。 */
  private present(context: UIContext): void {
    this.pending = false
    const token = this.showToken
    const action = this.state.onAction
    const duration = action === null ? this.plainDurationMs : this.actionDurationMs
    this.state.visible = true
    try {
      if (action === null) {
        context.getPromptAction().openToast({
          message: this.state.message,
          duration: duration,
          bottom: TOAST_BOTTOM_MARGIN,
          backgroundColor: AppColors.toastBg,
          textColor: AppColors.white,
          // 系统 Toast 默认带 COMPONENT_ULTRA_THICK 模糊背景，亮色主题下会把固定深色底冲成白色；
          // 必须显式关闭，backgroundColor 才会按原值生效（见 ShowToastOptions 声明）。
          backgroundBlurStyle: BlurStyle.NONE
        }).then((id: number): void => {
          // 连续提示或窗口切换时，只回收本次异步打开的旧提示。
          if (token === this.showToken) {
            this.toastId = id
          } else {
            context.getPromptAction().closeToast(id)
          }
        }).catch((error: Object): void => {
          if (token === this.showToken) this.closeToast()
          logger.warn('系统提示展示失败: %{public}s', formatError(error))
        })
      } else {
        const offset = TOAST_BOTTOM_MARGIN + (AppStorage.get<number>(KEY_NAV_BAR_HEIGHT) ?? 0)
        const param = new ToastOverlayParam(this.state.message, this.state.actionText, offset, (): void => {
          if (token !== this.showToken) return
          this.closeToast()
          action()
        })
        this.content = new ComponentContent(context, toastOverlayWrappedBuilder, param)
        context.getOverlayManager().addComponentContentWithOrder(this.content, LevelOrder.clamp(100000))
      }
      this.timer = setTimeout((): void => {
        if (token !== this.showToken) return
        // 原生 Toast 到期由系统自动移除。
        this.toastId = null
        this.closeToast()
      }, duration)
    } catch (error) {
      this.closeToast()
      logger.warn('显示提示失败: %{public}s', formatError(error))
    }
  }

  private closeToast(): void {
    this.showToken++
    clearTimeout(this.timer)
    this.pending = false
    this.state.visible = false
    this.state.message = ''
    this.state.actionText = ''
    this.state.onAction = null
    const content = this.content
    const id = this.toastId
    this.content = null
    this.toastId = null
    try {
      if (id !== null) this.uiContext?.getPromptAction().closeToast(id)
      if (content !== null) this.uiContext?.getOverlayManager().removeComponentContent(content)
    } catch (error) {
      logger.warn('移除提示失败: %{public}s', formatError(error))
    } finally {
      content?.dispose()
    }
  }
}
