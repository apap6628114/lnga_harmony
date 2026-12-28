import { AppColors } from '../constants/Constants'

/** 带操作的提示只在气泡内接收触摸，其他区域交给下层页面。 */
export class ToastOverlayParam {
  message: string
  actionText: string
  bottomOffset: number
  onAction: () => void

  constructor(message: string, actionText: string, bottomOffset: number, onAction: () => void) {
    this.message = message
    this.actionText = actionText
    this.bottomOffset = bottomOffset
    this.onAction = onAction
  }
}

@Builder
export function toastOverlayBuilder(param: ToastOverlayParam) {
  Stack({ alignContent: Alignment.Bottom }) {
    Row() {
      Text(param.message)
        .fontSize(14).fontColor(AppColors.white).flexShrink(1)
      Text(param.actionText)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppColors.primary)
        .margin({ left: 12 })
    }
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .borderRadius(20)
    .backgroundColor(AppColors.toastBg)
    .hitTestBehavior(HitTestMode.Block)
    .onClick((): void => { param.onAction() })
  }
  .width('100%').height('100%')
  .padding({ left: 16, right: 16, bottom: param.bottomOffset })
  .hitTestBehavior(HitTestMode.Transparent)
}

export const toastOverlayWrappedBuilder: WrappedBuilder<[ToastOverlayParam]> =
  wrapBuilder<[ToastOverlayParam]>(toastOverlayBuilder)
