import { describe, expect, it } from '@ohos/hypium'
import { ImageLoadStrategy, ThreadNavMode, ThreadRenderMode } from '../main/ets/common/constants/Constants'
import { SettingsDependencyPolicy } from '../main/ets/common/utils/SettingsDependencyPolicy'

/**
 * 设置页选项联动规则单元测试。
 *
 * 保护四组「父项决定子项是否还有意义」的行为：
 * 1. 阅读样式 / 楼层导航 → 帖子预加载、左右滑动翻页；
 * 2. 记录阅读进度 → 自动恢复阅读位置；
 * 3. 智感握姿 → 功能键靠左；
 * 4. 图片加载模式 → 显示帖子预览图。
 *
 * 仅验证纯规则；行的置灰、拦截点击与副标题呈现属 ArkUI 行为，不在 Local Test 范围。
 */
export default function settingsDependencyPolicyUnitTest(): void {
  describe('settingsDependencyPolicy', (): void => {
    it('recognizesTreeRenderMode', 0, (): void => {
      /* 默认样式只有 TREE 会挂载树页，其余取值按列表处理 */
      expect(SettingsDependencyPolicy.isTreeRenderMode(ThreadRenderMode.LIST)).assertFalse()
      expect(SettingsDependencyPolicy.isTreeRenderMode(ThreadRenderMode.TREE)).assertTrue()
    })

    it('disablesThreadNavigationUnderTreeReading', 0, (): void => {
      /* 树页没有楼层导航，只有列表样式消费 threadNavMode */
      expect(SettingsDependencyPolicy.isThreadNavAvailable(ThreadRenderMode.LIST)).assertTrue()
      expect(SettingsDependencyPolicy.isThreadNavAvailable(ThreadRenderMode.TREE)).assertFalse()
    })

    it('onlyPrefetchesThreadInSeamlessListReading', 0, (): void => {
      /* 帖子连续窗口预取仅在列表 + 无缝下运行；主题列表预取不受此规则约束 */
      expect(SettingsDependencyPolicy.isThreadPrefetchAvailable(
        ThreadRenderMode.LIST, ThreadNavMode.SEAMLESS)).assertTrue()
      expect(SettingsDependencyPolicy.isThreadPrefetchAvailable(
        ThreadRenderMode.LIST, ThreadNavMode.PAGE)).assertFalse()
      expect(SettingsDependencyPolicy.isThreadPrefetchAvailable(
        ThreadRenderMode.TREE, ThreadNavMode.SEAMLESS)).assertFalse()
      expect(SettingsDependencyPolicy.isThreadPrefetchAvailable(
        ThreadRenderMode.TREE, ThreadNavMode.PAGE)).assertFalse()
    })

    it('requiresListAndClassicPagingForSwipeTurning', 0, (): void => {
      /* 滑动翻页同时受阅读样式与传统翻页模式约束 */
      expect(SettingsDependencyPolicy.isSwipePageAvailable(
        ThreadRenderMode.LIST, ThreadNavMode.PAGE)).assertTrue()
      expect(SettingsDependencyPolicy.isSwipePageAvailable(
        ThreadRenderMode.LIST, ThreadNavMode.SEAMLESS)).assertFalse()
      expect(SettingsDependencyPolicy.isSwipePageAvailable(
        ThreadRenderMode.TREE, ThreadNavMode.PAGE)).assertFalse()
    })

    it('requiresProgressRecordingForAutoResume', 0, (): void => {
      /* 自动恢复以记录阅读进度为前提：关闭记录后恢复本身也不可配置 */
      expect(SettingsDependencyPolicy.isAutoResumeAvailable(true)).assertTrue()
      expect(SettingsDependencyPolicy.isAutoResumeAvailable(false)).assertFalse()
    })

    it('disablesManualGripSideWhileSmartGripIsOn', 0, (): void => {
      /* 智感握姿开启时方向由握姿决定，手动靠左只在关闭后生效 */
      expect(SettingsDependencyPolicy.isManualGripSideAvailable(false)).assertTrue()
      expect(SettingsDependencyPolicy.isManualGripSideAvailable(true)).assertFalse()
    })

    it('disablesTopicPreviewOnlyUnderManualImageLoading', 0, (): void => {
      /* 手动加载下预览图整块不渲染；仅 WiFi 下仍可能在 WiFi 时显示，保持可调 */
      expect(SettingsDependencyPolicy.isTopicPreviewAvailable(ImageLoadStrategy.ALWAYS)).assertTrue()
      expect(SettingsDependencyPolicy.isTopicPreviewAvailable(ImageLoadStrategy.WIFI_ONLY)).assertTrue()
      expect(SettingsDependencyPolicy.isTopicPreviewAvailable(ImageLoadStrategy.MANUAL)).assertFalse()
    })
  })
}
