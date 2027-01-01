import { ImageLoadStrategy, ThreadNavMode, ThreadRenderMode } from '../constants/Constants'

/**
 * 设置页选项联动规则（纯逻辑，无 UI / 无全局状态，可直接单测）。
 *
 * 规则只回答「另一项取某值时，这一项是否还有意义」，不修改任何设置：
 * 禁用只是暂时停用，已保存的值保留，条件恢复后继续生效。
 * 判定口径与实际消费方严格一致：
 * - `ActivityRouter` 仅在默认样式为 TREE 时挂载 `ThreadTreePanel`（树页不读楼层导航、预加载与滑动设置）；
 * - `ThreadPanel` 的连续窗口预取只在列表 + 无缝下运行，滑动翻页只在列表 + 传统翻页下生效；
 * - `TopicListPanel` 的主题列表预取只读 `prefetchPageCount`，不受阅读样式与楼层导航影响；
 * - `ThreadPanel` / `ThreadTreePanel` 的自动恢复都以 `recordReadingProgress` 开启为前提；
 * - `DisplaySettings.setSmartGrip` 在智感握姿开启时忽略 `manualLeft`；
 * - `TopicListPanel.shouldRenderPreview` 在图片加载策略为被动（手动加载）时不渲染预览图。
 */
export class SettingsDependencyPolicy {
  /**
   * 默认阅读样式是否走递进树页。
   *
   * 仅决定打开帖子时的默认挂载组件；递进树页仍可「切换为列表阅读」，
   * 但设置页按「默认阅读样式」的原始产品口径在 TREE 下弱化列表专属设置（保存值保留）。
   *
   * @param renderMode - 帖子默认阅读样式（`ThreadRenderMode.LIST` / `ThreadRenderMode.TREE`）
   * @returns 是否为递进树样式
   */
  static isTreeRenderMode(renderMode: string): boolean {
    return renderMode === ThreadRenderMode.TREE
  }

  /**
   * 帖子楼层导航（无缝 / 传统翻页）是否生效。
   *
   * 只有列表阅读页消费该设置；递进树页按引用关系展示，不存在楼层分页导航。
   * 默认 TREE 下设置页弱化/禁用它（保存值保留，切回 LIST 后继续生效）。
   *
   * @param renderMode - 帖子默认阅读样式
   * @returns 是否生效
   */
  static isThreadNavAvailable(renderMode: string): boolean {
    return renderMode !== ThreadRenderMode.TREE
  }

  /**
   * 预加载页数是否作用于「帖子连续窗口」。
   *
   * 仅在列表 + 无缝加载下运行；默认 TREE 下置灰（保存值保留）。
   * 主题列表的预加载独立于阅读样式与楼层导航，不受本方法约束。
   *
   * @param renderMode - 帖子默认阅读样式
   * @param navMode - 帖子楼层导航模式
   * @returns 是否用于帖子页预加载
   */
  static isThreadPrefetchAvailable(renderMode: string, navMode: string): boolean {
    return renderMode !== ThreadRenderMode.TREE && navMode !== ThreadNavMode.PAGE
  }

  /**
   * 左右滑动翻页是否可用：需为列表样式且已选传统翻页。
   *
   * @param renderMode - 帖子默认阅读样式
   * @param navMode - 帖子楼层导航模式
   * @returns 是否可配置滑动翻页
   */
  static isSwipePageAvailable(renderMode: string, navMode: string): boolean {
    return renderMode !== ThreadRenderMode.TREE && navMode === ThreadNavMode.PAGE
  }

  /**
   * 自动恢复阅读位置是否可用：必须先开启记录阅读进度。
   *
   * @param recordReadingProgress - 是否记录阅读进度
   * @returns 是否可配置自动恢复
   */
  static isAutoResumeAvailable(recordReadingProgress: boolean): boolean {
    return recordReadingProgress
  }

  /**
   * 功能键靠左是否可用：智感握姿开启时方向由握姿决定。
   *
   * @param smartGrip - 是否开启智感握姿
   * @returns 是否可手动指定功能键方向
   */
  static isManualGripSideAvailable(smartGrip: boolean): boolean {
    return !smartGrip
  }

  /**
   * 「显示帖子预览图」开关是否可调。
   *
   * 手动加载策略下预览图整块不渲染，开关不会生效；仅在 WiFi 下加载时，
   * 处于 WiFi 仍可显示预览图，因此保持可调，只在界面上说明条件。
   *
   * @param imageLoadStrategy - 图片加载策略（参见 `ImageLoadStrategy`）
   * @returns 开关是否可调
   */
  static isTopicPreviewAvailable(imageLoadStrategy: string): boolean {
    return imageLoadStrategy !== ImageLoadStrategy.MANUAL
  }
}
