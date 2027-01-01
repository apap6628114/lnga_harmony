import { AppColors } from '../constants/Constants'
import { unescapeHtml } from '../../parser/_shared/HtmlEntityCodec'
import { decodeAnonymousName } from '../../parser/AnonymousParser'

@Component
export struct AnonymousName {
  @Prop author: string = ''
  @Prop isAnonymous: boolean = false
  @Prop fontSize: number = 14
  @Prop normalColor: ResourceColor = AppColors.textTertiary
  /** 匿名/匿名标识的弱化色；系统材质弹窗内传自适应次要前景。 */
  @Prop mutedColor: ResourceColor = AppColors.textTertiary
  /** 是否处于禁言状态（服务端 mute_time / buffs 105 判定），渲染「禁言中」红色徽章 */
  @Prop isMuted: boolean = false
  /**
   * 作者名是否允许长按选字复制。
   *
   * 默认关闭：多数调用点在「整行/整卡点击」容器内（楼层头、树节点、列表卡片），
   * `Text.copyOption` 会监听点击并抢占父级导航；仅无点击冲突的调用点（评论区、热回复）
   * 显式传 `true`。`(匿名)` / `禁言中` 徽章始终保持不可选。
   */
  @Prop copyable: boolean = false

  build() {
    Row() {
      Text(this.isAnonymous ? decodeAnonymousName(this.author) : unescapeHtml(this.author))
        .fontSize(this.fontSize)
        .fontColor(this.isAnonymous ? this.mutedColor : this.normalColor)
        .fontWeight(FontWeight.Medium)
        .copyOption(this.copyable ? CopyOptions.LocalDevice : CopyOptions.None)
        .draggable(false)
      if (this.isAnonymous) {
        Text('(匿名)')
          .fontSize(Math.max(10, this.fontSize - 3))
          .fontColor(this.mutedColor)
          .margin({ left: 4 })
      }
      if (this.isMuted) {
        Text('禁言中')
          .fontSize(Math.max(10, this.fontSize - 3))
          .fontColor(AppColors.white)
          .backgroundColor(AppColors.destructive)
          .borderRadius(4)
          .padding({ left: 5, right: 5, top: 2, bottom: 2 })
          .margin({ left: 4 })
      }
    }
  }
}
