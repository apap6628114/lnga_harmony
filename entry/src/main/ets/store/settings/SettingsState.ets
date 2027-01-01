import { ImageLoadStrategy, ThreadNavMode, ThreadRenderMode } from '../../common/constants/Constants'
import { SIDEBAR_DEFAULT_VP, BOARD_RATIO_DEFAULT } from '../../common/utils/ColumnLayoutMath'
import { FavBoard } from '../../model/SocialEntries'
import type { BlacklistEntry } from '../../model/SocialEntries'
import { FilterKeyword } from '../../model/FilterKeyword'
import type { UserNoteEntry } from '../../model/NoteInfo'
import type { AiProviderProfile } from '../../model/AiConfig'
import type { AiSearchProfile } from '../../model/AiSearchConfig'
import { AiToolSettings } from '../../model/AiToolConfig'
import { AiMemorySettings } from '../../model/AiMemoryConfig'
import { AiAgentPreset } from '../../model/AiAgentPreset'


/**
 * 用户设置持久化根状态。
 *
 * 设置字段由各域子 store 通过共享引用直接读写，保持 @Observed 响应式不断。
 */
@Observed
export class SettingsState {
  searchHistory: string[] = []
  blacklist: BlacklistEntry[] = []
  filterKeywords: FilterKeyword[] = []
  favorites: FavBoard[] = []
  fontSize: number = 15
  topicFontSize: number = 15
  domainIndex: number = 0
  autoCheckin: boolean = false
  lastCheckinDate: string = ''
  notes: UserNoteEntry[] = []
  holdingHand: number = 2
  manualLeft: boolean = false
  smartGrip: boolean = true
  showSignature: boolean = true
  ttsPerson: number = 13
  ttsSpeed: number = 1.0
  ttsVolume: number = 1.0
  ttsPitch: number = 1.0
  imageLoadStrategy: string = ImageLoadStrategy.ALWAYS
  /**
   * 显示帖子预览图（主题列表卡片的首帖附件缩略图）。
   *
   * 默认开启：列表卡片直接展示首帖预览图，用户可在设置页关闭；生效仍受
   * `imageLoadStrategy` 约束（手动 / 非 WiFi 的"仅 WiFi"模式下只显示占位）。
   * 设计见 docs/TOPIC_PREVIEW_DESIGN.md §8。
   */
  showTopicPreview: boolean = true
  threadNavMode: string = ThreadNavMode.SEAMLESS
  swipePageEnabled: boolean = false
  /**
   * 帖子阅读样式（`ThreadRenderMode.LIST` / `ThreadRenderMode.TREE`）。
   *
   * 只决定「打开帖子时的默认样式」；单个帖子会话内的临时切换由 ThreadPanel 自行维护，
   * 不写回本字段。持久化为字符串（与 `threadNavMode` 同构）。
   */
  threadRenderMode: string = ThreadRenderMode.LIST
  quoteDialogEnabled: boolean = false
  /** 预加载页数（0=关闭，1~5=向前预加载 N 页） */
  prefetchPageCount: number = 1
  /** 记录帖子阅读进度：开启后保存最近阅读位置 */
  recordReadingProgress: boolean = true
  autoResumeReading: boolean = false
  /** 视频默认是否静音（全局开关，false=有声） */
  videoMuted: boolean = false
  /** 没有可用 App Linking 应用时，是否在应用内 WebView 打开 URL */
  useInternalWebView: boolean = true
  /** 调试模式（控制额外诊断信息输出）。 */
  debugMode: boolean = false
  /** 自定义 AI 提供方配置列表 */
  aiProfiles: AiProviderProfile[] = []
  /** 当前激活的自定义 AI 配置 ID */
  activeAiProfileId: string = ''
  /** 搜索服务配置列表（联网工具执行后端） */
  aiSearchProfiles: AiSearchProfile[] = []
  /** 当前激活的搜索服务配置 ID */
  activeAiSearchProfileId: string = ''
  /** 各场景自定义 system prompt（key=场景ID, value=用户自定义文本） */
  scenarioSystemPrompts: Record<string, string> = {}
  /**
   * 全局 AI 工具设置。
   *
   * 工具是客户端能力，所有 AI 配置共用这一份开关与轮数；
   * 不再有 `AiProviderProfile.toolsEnabled` 那类按模型区分的字段。
   */
  aiToolSettings: AiToolSettings = new AiToolSettings()
  /**
   * 对话框记忆档位（裁剪时保留多少历史）。
   *
   * 与 `aiToolSettings` 分开：工具设置管"能用什么、跑几轮"，
   * 这里管"记得住多少"。默认长记忆。
   */
  aiMemorySettings: AiMemorySettings = new AiMemorySettings()
  /** AI 任务（预设）列表，含内置任务（builtin=true） */
  aiPresets: AiAgentPreset[] = []
  /**
   * md（两列）侧边栏宽度（vp）。默认 `SIDEBAR_DEFAULT_VP`，与改造前的固定 180 一致。
   *
   * 注：「列占比模式」开关**不在这里** —— 它是纯内存态（见 `KEY_COLUMN_RATIO_MODE`）。
   */
  columnSidebarMd: number = SIDEBAR_DEFAULT_VP
  /** lg（三列）侧边栏宽度（vp），默认同 md。 */
  columnSidebarLg: number = SIDEBAR_DEFAULT_VP
  /**
   * lg 板块列在内容区（窗口 − 侧边栏）中的占比。默认 `BOARD_RATIO_DEFAULT`，
   * 即改造前的 40 : 60。
   */
  columnBoardRatioLg: number = BOARD_RATIO_DEFAULT
}
