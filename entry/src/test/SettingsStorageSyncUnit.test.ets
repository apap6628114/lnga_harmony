import { describe, expect, it } from '@ohos/hypium'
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
} from '../main/ets/common/constants/AppStorageKeys'
import { ImageLoadStrategy } from '../main/ets/common/constants/Constants'
import { BOARD_RATIO_DEFAULT, SIDEBAR_DEFAULT_VP } from '../main/ets/common/utils/ColumnLayoutMath'
import { SettingsStorageEntry, SettingsStorageProjection } from '../main/ets/common/utils/SettingsStorageProjection'
import { SettingsState } from '../main/ets/store/settings/SettingsState'

/** `manualGripSide` 的 AppStorage 键（与 @StorageProp 字面量手工对齐）。 */
const MANUAL_GRIP_SIDE_KEY: string = 'manualGripSide'

/** 设置统一发布必须覆盖的全部 AppStorage 键（共 13 个）。 */
const EXPECTED_KEYS: string[] = [
  KEY_SHOW_SIGNATURE,
  KEY_IMAGE_LOAD_STRATEGY,
  KEY_SHOW_TOPIC_PREVIEW,
  KEY_VIDEO_MUTED,
  KEY_USE_INTERNAL_WEBVIEW,
  KEY_DEBUG_MODE,
  KEY_CONTENT_FONT_SIZE,
  KEY_TOPIC_FONT_SIZE,
  MANUAL_GRIP_SIDE_KEY,
  KEY_COLUMN_RATIO_MODE,
  KEY_COLUMN_SIDEBAR_MD,
  KEY_COLUMN_SIDEBAR_LG,
  KEY_COLUMN_BOARD_RATIO_LG
]

/**
 * 在投影结果中按 key 查找条目。
 *
 * 找不到时返回带 `__missing__:` 前缀的占位条目，让后续断言能直接报出缺失的键。
 *
 * @param entries - 投影结果
 * @param key - 待查找的 AppStorage 键
 * @returns 命中的条目；未命中时为占位条目
 */
function findEntry(entries: SettingsStorageEntry[], key: string): SettingsStorageEntry {
  for (let i: number = 0; i < entries.length; i++) {
    if (entries[i].key === key) {
      return entries[i]
    }
  }
  return new SettingsStorageEntry('__missing__:' + key, '')
}

/**
 * 断言投影结果恰好覆盖全部预期键：键数量一致，且每个键存在、唯一。
 *
 * @param entries - 投影结果
 */
function assertCompleteKeySet(entries: SettingsStorageEntry[]): void {
  expect(entries.length).assertEqual(EXPECTED_KEYS.length)
  for (let i: number = 0; i < EXPECTED_KEYS.length; i++) {
    let occurrences: number = 0
    for (let j: number = 0; j < entries.length; j++) {
      if (entries[j].key === EXPECTED_KEYS[i]) {
        occurrences++
      }
    }
    expect(occurrences).assertEqual(1)
  }
}

/**
 * 注册设置 Store -> AppStorage 统一发布投影回归测试。
 *
 * 保护清空本地数据（只走 SettingsStore.reset、不重载）后的发布不变量：
 * 1. 默认状态（reset 后的 SettingsState）必须生成完整 13 个键，且每个键回写为默认值；
 * 2. 非默认状态必须把各字段与派生值原样映射到对应键（含 manualGripSide 与列布局）；
 * 3. columnRatioMode 是纯内存临时模式，任何状态下发布值都必须为 false；
 * 4. manualGripSide 按 smartGrip + manualLeft 的 0/1/2 口径派生，与 DisplaySettings 一致。
 *
 * 只构造纯数据 SettingsState 与纯投影，不构造依赖 Preferences/Theme 的完整 SettingsStore。
 */
export default function settingsStorageSyncUnitTest(): void {
  describe('settingsStorageProjection', (): void => {
    it('projectsCompleteKeysWithDefaultResetValues', 0, (): void => {
      const state: SettingsState = new SettingsState()
      const entries: SettingsStorageEntry[] = SettingsStorageProjection.project(state)

      /* reset() 新建默认 SettingsState 后经同一投影回写：全部键回到默认值 */
      assertCompleteKeySet(entries)
      expect(findEntry(entries, KEY_SHOW_SIGNATURE).value).assertEqual(true)
      expect(findEntry(entries, KEY_IMAGE_LOAD_STRATEGY).value).assertEqual(ImageLoadStrategy.ALWAYS)
      expect(findEntry(entries, KEY_SHOW_TOPIC_PREVIEW).value).assertEqual(true)
      expect(findEntry(entries, KEY_VIDEO_MUTED).value).assertEqual(false)
      expect(findEntry(entries, KEY_USE_INTERNAL_WEBVIEW).value).assertEqual(true)
      expect(findEntry(entries, KEY_DEBUG_MODE).value).assertEqual(false)
      expect(findEntry(entries, KEY_CONTENT_FONT_SIZE).value).assertEqual(15)
      expect(findEntry(entries, KEY_TOPIC_FONT_SIZE).value).assertEqual(15)
      expect(findEntry(entries, MANUAL_GRIP_SIDE_KEY).value).assertEqual(0)
      expect(findEntry(entries, KEY_COLUMN_RATIO_MODE).value).assertEqual(false)
      expect(findEntry(entries, KEY_COLUMN_SIDEBAR_MD).value).assertEqual(SIDEBAR_DEFAULT_VP)
      expect(findEntry(entries, KEY_COLUMN_SIDEBAR_LG).value).assertEqual(SIDEBAR_DEFAULT_VP)
      expect(findEntry(entries, KEY_COLUMN_BOARD_RATIO_LG).value).assertEqual(BOARD_RATIO_DEFAULT)
    })

    it('projectsNonDefaultStateValues', 0, (): void => {
      const state: SettingsState = new SettingsState()
      state.showSignature = false
      state.imageLoadStrategy = ImageLoadStrategy.MANUAL
      state.showTopicPreview = false
      state.videoMuted = true
      state.useInternalWebView = false
      state.debugMode = true
      state.fontSize = 21
      state.topicFontSize = 19
      state.smartGrip = false
      state.manualLeft = true
      state.columnSidebarMd = 240
      state.columnSidebarLg = 260
      state.columnBoardRatioLg = 0.55
      const entries: SettingsStorageEntry[] = SettingsStorageProjection.project(state)

      assertCompleteKeySet(entries)
      expect(findEntry(entries, KEY_SHOW_SIGNATURE).value).assertEqual(false)
      expect(findEntry(entries, KEY_IMAGE_LOAD_STRATEGY).value).assertEqual(ImageLoadStrategy.MANUAL)
      expect(findEntry(entries, KEY_SHOW_TOPIC_PREVIEW).value).assertEqual(false)
      expect(findEntry(entries, KEY_VIDEO_MUTED).value).assertEqual(true)
      expect(findEntry(entries, KEY_USE_INTERNAL_WEBVIEW).value).assertEqual(false)
      expect(findEntry(entries, KEY_DEBUG_MODE).value).assertEqual(true)
      expect(findEntry(entries, KEY_CONTENT_FONT_SIZE).value).assertEqual(21)
      expect(findEntry(entries, KEY_TOPIC_FONT_SIZE).value).assertEqual(19)
      expect(findEntry(entries, MANUAL_GRIP_SIDE_KEY).value).assertEqual(1)
      /* 列占比模式不随状态变化：任何状态下统一发布都回到 false */
      expect(findEntry(entries, KEY_COLUMN_RATIO_MODE).value).assertEqual(false)
      expect(findEntry(entries, KEY_COLUMN_SIDEBAR_MD).value).assertEqual(240)
      expect(findEntry(entries, KEY_COLUMN_SIDEBAR_LG).value).assertEqual(260)
      expect(findEntry(entries, KEY_COLUMN_BOARD_RATIO_LG).value).assertEqual(0.55)
    })

    it('derivesManualGripSideForAllGripModes', 0, (): void => {
      const state: SettingsState = new SettingsState()
      state.smartGrip = true
      state.manualLeft = true
      expect(findEntry(SettingsStorageProjection.project(state), MANUAL_GRIP_SIDE_KEY).value).assertEqual(0)

      state.smartGrip = false
      state.manualLeft = true
      expect(findEntry(SettingsStorageProjection.project(state), MANUAL_GRIP_SIDE_KEY).value).assertEqual(1)

      state.manualLeft = false
      expect(findEntry(SettingsStorageProjection.project(state), MANUAL_GRIP_SIDE_KEY).value).assertEqual(2)
    })
  })
}
