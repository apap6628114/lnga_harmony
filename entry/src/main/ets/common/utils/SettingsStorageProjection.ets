import { SettingsState } from '../../store/settings/SettingsState'
import {
  KEY_COLUMN_BOARD_RATIO_LG,
  KEY_COLUMN_RATIO_MODE,
  KEY_COLUMN_SIDEBAR_LG,
  KEY_COLUMN_SIDEBAR_MD,
  KEY_CONTENT_FONT_SIZE,
  KEY_DEBUG_MODE,
  KEY_IMAGE_LOAD_STRATEGY,
  KEY_SHOW_SIGNATURE,
  KEY_SHOW_TOPIC_PREVIEW,
  KEY_TOPIC_FONT_SIZE,
  KEY_USE_INTERNAL_WEBVIEW,
  KEY_VIDEO_MUTED
} from '../constants/AppStorageKeys'

/**
 * `manualGripSide` 的 AppStorage 键。
 *
 * 与 `DisplaySettings.publishManualGripSide()` 及各处 `@StorageProp('manualGripSide')`
 * 的字面量手工对齐（装饰器参数无法引用导入常量，口径同 `AppStorageKeys`）。
 */
const MANUAL_GRIP_SIDE_KEY: string = 'manualGripSide'

/**
 * 一条待写入 AppStorage 的键值投影。
 *
 * 设置域发布的值仅限 boolean / number / string 三种基础类型。
 */
export class SettingsStorageEntry {
  /** AppStorage 键名 */
  key: string
  /** 待写入的键值 */
  value: boolean | number | string

  constructor(key: string, value: boolean | number | string) {
    this.key = key
    this.value = value
  }
}

/**
 * 设置 Store -> AppStorage 的纯逻辑投影。
 *
 * 集中列出「设置状态变化后需要发布给 @StorageProp / AppStorage.get 消费者的全部键」，
 * 供 `SettingsStore.publishAppStorage()` 在 `loadUserSettings()` 与 `reset()` 中共用：
 * 两个入口都只遍历本投影结果写 AppStorage，不再各自维护一份键清单，避免清空本地数据
 * （只走 reset、不重载）时部分键残留旧值而 state 已回到默认。
 *
 * 覆盖键（共 13 个）：
 * - 显示 / 媒体 / 设备：showSignature、imageLoadStrategy、showTopicPreview、videoMuted、
 *   useInternalWebView、nga_debugMode、contentFontSize、topicFontSize；
 * - 派生：manualGripSide（smartGrip + manualLeft，0=智感握姿接管 / 1=靠左 / 2=靠右，
 *   与 `DisplaySettings.publishManualGripSide()` 同口径）；
 * - 列布局：columnRatioMode（纯内存开关，发布时恒为 false）、columnSidebarWidthMd、
 *   columnSidebarWidthLg、columnBoardRatioLg。
 *
 * 纯函数，不读写 AppStorage、不持久化，可直接 Local Test。
 */
export class SettingsStorageProjection {
  /**
   * 把设置状态投影为完整的 AppStorage 键值列表。
   *
   * @param state - 设置根状态（默认状态或已从持久化加载的状态）
   * @returns 待发布的键值列表（键集合完整且无重复）
   */
  static project(state: SettingsState): SettingsStorageEntry[] {
    const entries: SettingsStorageEntry[] = []
    entries.push(new SettingsStorageEntry(KEY_SHOW_SIGNATURE, state.showSignature))
    entries.push(new SettingsStorageEntry(KEY_IMAGE_LOAD_STRATEGY, state.imageLoadStrategy))
    entries.push(new SettingsStorageEntry(KEY_SHOW_TOPIC_PREVIEW, state.showTopicPreview))
    entries.push(new SettingsStorageEntry(KEY_VIDEO_MUTED, state.videoMuted))
    entries.push(new SettingsStorageEntry(KEY_USE_INTERNAL_WEBVIEW, state.useInternalWebView))
    entries.push(new SettingsStorageEntry(KEY_DEBUG_MODE, state.debugMode))
    entries.push(new SettingsStorageEntry(KEY_CONTENT_FONT_SIZE, state.fontSize))
    entries.push(new SettingsStorageEntry(KEY_TOPIC_FONT_SIZE, state.topicFontSize))
    entries.push(new SettingsStorageEntry(
      MANUAL_GRIP_SIDE_KEY, SettingsStorageProjection.manualGripSide(state)))
    entries.push(new SettingsStorageEntry(KEY_COLUMN_RATIO_MODE, false))
    entries.push(new SettingsStorageEntry(KEY_COLUMN_SIDEBAR_MD, state.columnSidebarMd))
    entries.push(new SettingsStorageEntry(KEY_COLUMN_SIDEBAR_LG, state.columnSidebarLg))
    entries.push(new SettingsStorageEntry(KEY_COLUMN_BOARD_RATIO_LG, state.columnBoardRatioLg))
    return entries
  }

  /**
   * 计算 manualGripSide 派生值（与 DisplaySettings.publishManualGripSide 同口径）。
   *
   * @param state - 设置根状态
   * @returns 0=智感握姿接管、1=手动靠左、2=手动靠右
   */
  private static manualGripSide(state: SettingsState): number {
    return state.smartGrip ? 0 : (state.manualLeft ? 1 : 2)
  }
}
