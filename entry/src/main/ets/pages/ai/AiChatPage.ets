import { ChatMessage, RequestCanceller } from '../../service/ai/AiProtocolTypes'
import {
  chatCompleteWithActiveAiStream,
  formatAiCompletionError,
  getReadyToolNames,
  ToolInvocationCallback,
  AiChatResult,
  AiConversationMemory
} from '../../service/ai/ActiveAiService'
import { AiToolCard, AiToolInvocation, AiToolSource } from '../../service/ai/tools/AiToolAdapter'
import { ContextUsage } from '../../service/ai/ContextBudget'
import {
  AiAgentPreset,
  AiTaskContext,
  PRESET_ENTRY_GLOBAL,
  presetAllowsTool,
  presetToolNames
} from '../../model/AiAgentPreset'
import {
  AI_TOOL_CATALOG,
  AiToolMeta,
  TOOL_REQUIRES_LOGIN,
  aiToolTitle
} from '../../model/AiToolConfig'
import { aiSearchProviderRegistry } from '../../service/ai/search/SearchProviderRegistry'
import { AiSearchProvider } from '../../service/ai/search/AiSearchProvider'
import { AiSearchProfile } from '../../model/AiSearchConfig'
import {
  AI_SESSION_ROLE_ASSISTANT,
  AI_SESSION_ROLE_USER,
  AiSession,
  AiSessionMessage,
  MAX_AI_SESSION_TOOL_NOTES,
  formatAiSessionTime,
  sessionSubtitle
} from '../../model/AiSession'
import { MdContentView } from '../../common/components/MdContentView'
import { MdStreamingContentView } from '../../common/components/MdStreamingContentView'
import { PanelNavBar } from '../../common/components/PanelNavBar'
import { AppColors, NAV_BAR_H } from '../../common/constants/Constants'
import { appStore } from '../../store/AppStore'
import { routerStore, Screen } from '../../store/RouterStore'
import { PageScope } from '../../common/concurrency/PageScope'
import { UIMaterialManager } from '../../common/managers/UIMaterialManager'
import { resolveKeyboardAppearance } from '../../common/utils/KeyboardAppearanceUtils'
import { openSystemLink } from '../../common/utils/LinkUtils'
import { pasteboard } from '@kit.BasicServicesKit'
import { common } from '@kit.AbilityKit'
import { AlertDialog } from '@kit.ArkUI'

/** 流式输出默认刷新间隔毫秒数 */
const DEFAULT_FLUSH_INTERVAL_MS: number = 80
/** 流式输出最小刷新间隔毫秒数（最快刷新频率） */
const MIN_FLUSH_INTERVAL_MS: number = 30
/** 流式输出最大刷新间隔毫秒数（最慢刷新频率） */
const MAX_FLUSH_INTERVAL_MS: number = 200
/** chunk 间隔小于此值（毫秒）视为密集到达，加速刷新。应略大于 MIN_FLUSH_INTERVAL_MS，避免临界震荡。 */
const CHUNK_BURST_THRESHOLD_MS: number = 40
/** chunk 间隔大于此值（毫秒）视为稀疏到达，减速刷新节省资源。应略小于 MAX_FLUSH_INTERVAL_MS。 */
const CHUNK_SPARSE_THRESHOLD_MS: number = 180
/** 密集到达时刷新间隔的衰减系数（×0.7 ≈ 每步缩短 30%）。指数衰减比线性加减收敛更快。 */
const FLUSH_DECAY_RATE: number = 0.7
/** 稀疏到达时刷新间隔的增量（毫秒）。线性回升，避免极端情况下间隔过小。 */
const FLUSH_IDLE_INCREASE: number = 20
/** 气泡内最多展示的引用来源条数。 */
const MAX_VISIBLE_SOURCES: number = 4
/** 气泡内最多展示的结果卡片数。 */
const MAX_VISIBLE_CARDS: number = 6

/**
 * 聊天气泡。
 *
 * 每条气泡代表对话中的一轮发言。isStreaming 为 true 时
 * 表示 AI 仍在生成中，UI 应显示加载动画。
 */
class ChatBubble {
  /** 唯一标识，用于 ForEach key 生成。一旦赋值不会改变。 */
  readonly id: string
  /** 发言角色 */
  role: string = 'user'
  /** 消息内容（用户为纯文本，AI 为 Markdown） */
  content: string = ''
  /** AI 是否仍在流式生成中 */
  isStreaming: boolean = false
  /** 本轮工具调用时间线 */
  toolInvocations: AiToolInvocation[] = []
  /** 本轮引用来源 */
  sources: AiToolSource[] = []
  /** 本轮可点击卡片（帖子 / 版块 / 用户） */
  cards: AiToolCard[] = []
  /** 是否被用户主动停止 */
  stopped: boolean = false
  /** 是否调用失败（可重试） */
  failed: boolean = false
  /**
   * 是否为本机生成的提示文案（错误说明、空回答兜底等）。
   *
   * 这类内容不属于模型回复，不能作为 assistant 历史回传给下一轮。
   */
  localOnly: boolean = false
  /**
   * 工具证据行（这一轮读过什么）。
   *
   * 与 `toolInvocations` 的分工：后者是**本轮实时时间线**（含状态 / 耗时 / 缓存标记），
   * 只在页面生命周期内存在；本字段是**可持久化的短摘要**，恢复历史会话后靠它展示
   * "这轮依据什么"。两者都不会进请求体。
   */
  evidence: string[] = []
  /**
   * 客户端追加在回答末尾的提示（截断 / 轮数 / 预算 / 超窗重试）。
   *
   * 与 `content` 分开存放：这些提示不是模型说的话，不能写进会话、也不能作为
   * assistant 历史回传给下一轮（否则模型会看到自己"说过"客户端文案）。
   * 只用于当轮渲染。
   */
  notice: string = ''

  constructor(role: string, content: string, isStreaming: boolean) {
    this.id = 'cb_' + Date.now() + '_' + Math.floor(Math.random() * 100000)
    this.role = role
    this.content = content
    this.isStreaming = isStreaming
  }
}

/** 从路由参数里读字符串。 */
function readParam(params: Record<string, Object>, key: string): string {
  const value: Object | undefined = params[key]
  return typeof value === 'string' ? (value as string) : ''
}

/**
 * 工具可用性摘要（用于对话页的工具声明面板）。
 */
class AiToolSummary {
  /** 工具名 */
  name: string = ''
  /** 展示名 */
  title: string = ''
  /** 当前是否可用 */
  ready: boolean = false
  /** 不可用原因 */
  reason: string = ''
}

/**
 * AI 对话页 — 任务化 Agent 聊天界面。
 *
 * 与改造前的差异：
 * - 支持「任务」（AiAgentPreset）：任务决定 system prompt 与可用工具；
 * - 不再由调用方拼死数据，改为把帖子 / 用户 / 版块标识放进上下文，模型调用工具按需读取；
 * - AI 回答里的帖子 / 版块 / 用户卡片可直接点击跳转原生页面。
 *
 * 路由参数：
 * - initialPrompt: string — 预填充的第一条用户消息
 * - title: string — 导航栏标题
 * - presetId / scenario: string — 任务标识（不传为自由对话）
 * - tid / pid / threadTitle / uid / userName / fid / forumName — 页面上下文
 */
@Entry
@Component
struct AiChatPage {
  /** 对话气泡列表 */
  @State private bubbles: ChatBubble[] = []
  /** 输入框文本 */
  @State private inputText: string = ''
  /** 是否正在等待 AI 响应 */
  @State private isSending: boolean = false
  /** AI 流式输出当前累积文本（渲染用） */
  @State private streamingText: string = ''
  /** AI 处理阶段状态文案 */
  @State private aiStatus: string = ''
  /** 当前轮工具调用时间线 */
  @State private toolInvocations: AiToolInvocation[] = []
  /**
   * 最近一轮的上下文占用比例（0..1，用于输入栏上方的记忆条）。
   *
   * 拆成 number 而不是直接持有 `ContextUsage` 对象：V1 状态对类实例的属性变化
   * 观测不可靠，数字整体赋值才稳定触发刷新。
   */
  @State private memoryRatio: number = 0
  /** 记忆条文案（空串表示尚未计算，不显示）。 */
  @State private memoryText: string = ''
  /** 导航栏标题 */
  @State private title: string = 'AI 助手'
  /** 当前任务名称（空表示自由对话） */
  @State private taskName: string = ''
  /** 当前任务可用工具说明 */
  @State private taskToolsHint: string = ''
  /** 当前任务描述 */
  @State private taskDescription: string = ''
  /** 可选任务列表（用于空状态与切换面板） */
  @State private tasks: AiAgentPreset[] = []
  /** 当前任务范围内可用的工具清单（用于声明面板）。 */
  @State private toolSummaries: AiToolSummary[] = []
  /** 是否展开任务选择面板 */
  @State private showTaskPicker: boolean = false
  /** 历史会话列表（打开历史面板时刷新） */
  @State private historySessions: AiSession[] = []
  /** 是否展开历史会话面板 */
  @State private showHistory: boolean = false
  /** 状态栏高度。 */
  @StorageProp('statusBarHeight') statusBarHeight: number = 0
  /**
   * 当前生效明暗色模式。
   *
   * 底部追问输入框的键盘沉浸样式必须按**应用主题**（而非系统模式）取色，
   * 否则固定主题与系统模式相反时键盘配色错配（见 `KeyboardAppearanceUtils` 文件头）。
   */
  @StorageProp('effectiveColorMode') effectiveColorMode: string = 'light'
  /** 标题栏渐变模糊与偏色的滚动联动进度。 */
  @State private titleScrollEffectProgress: number = 0
  /** 初始 prompt */
  private initialPrompt: string = ''
  /** 当前任务（空表示自由对话） */
  private preset: AiAgentPreset | null = null
  /** 当前会话（对话记忆的载体；首次产生消息后才落盘） */
  private session: AiSession | null = null
  /** 页面上下文（帖子 / 用户 / 版块标识） */
  private taskContext: AiTaskContext = new AiTaskContext()
  /** 流式输出完整缓冲，普通字段更新不会触发 ArkUI 重建。 */
  private streamBuffer: string = ''
  /** 流式输出刷新定时器句柄。 */
  private streamFlushTimer: number = -1
  /** 流式输出滚动定时器句柄。 */
  private streamScrollTimer: number = -1
  /** 上一次收到 chunk 的时间戳（毫秒），用于自适应频率调整。 */
  private lastChunkTimeMs: number = 0
  /** 当前自适应刷新间隔。 */
  private adaptiveFlushMs: number = DEFAULT_FLUSH_INTERVAL_MS
  /** 页面出现会话作用域，驱动异步回调的存活与代际校验。 */
  private scope: PageScope = new PageScope()
  /** 当前请求取消令牌（停止生成 / 页面销毁时中断请求）。 */
  private requestCanceller: RequestCanceller = new RequestCanceller()
  /** 用户是否主动点了「停止」。 */
  private userStopped: boolean = false

  /** 滚动控制器 */
  private scroller: Scroller = new Scroller()

  /**
   * 清空全部对话记录确认框。
   *
   * 与浏览历史面板同一套写法：官方 `AlertDialog` + 系统沉浸材质 + 统一遮罩资源
   * （`UIMaterialManager.scrim`），不再用页面内手搓的 0x66000000 蒙层。
   */
  private clearHistoryDialogController: CustomDialogController = new CustomDialogController({
    backgroundColor: Color.Transparent,
    systemMaterial: UIMaterialManager.dialogMaterial,
    maskColor: UIMaterialManager.scrim,
    builder: AlertDialog({
      primaryTitle: '清空对话记录',
      content: '删除本机保存的全部 AI 对话？此操作不可撤销。',
      primaryButton: {
        value: '清空',
        fontColor: AppColors.white,
        background: AppColors.destructive,
        action: () => {
          this.clearAllHistory()
        }
      },
      secondaryButton: {
        value: '取消'
      }
    }),
    autoCancel: true
  })

  aboutToAppear(): void {
    this.scope.begin()
    const params: Record<string, Object> = this.getUIContext().getRouter().getParams() as Record<string, Object>
    const sessionId: string = params ? readParam(params, 'sessionId') : ''
    if (params) {
      this.initialPrompt = readParam(params, 'initialPrompt')
      const t: string = readParam(params, 'title')
      if (t.length > 0) {
        this.title = t
      }
      // 任务标识：新参数 presetId 优先，兼容旧参数 scenario
      let presetId: string = readParam(params, 'presetId')
      if (presetId.length === 0) {
        presetId = readParam(params, 'scenario')
      }
      this.taskContext.tid = readParam(params, 'tid')
      this.taskContext.pid = readParam(params, 'pid')
      this.taskContext.threadTitle = readParam(params, 'threadTitle')
      this.taskContext.uid = readParam(params, 'uid')
      this.taskContext.userName = readParam(params, 'userName')
      this.taskContext.fid = readParam(params, 'fid')
      this.taskContext.forumName = readParam(params, 'forumName')
      if (presetId.length > 0) {
        this.applyPresetById(presetId, false)
      }
    }
    this.tasks = appStore.settingsStore.listAiPresetsByEntry(PRESET_ENTRY_GLOBAL)
    // 自由对话（无 presetId）时 applyPresetById 不会被调用，这里补一次工具声明
    this.refreshToolSummaries()
    /*
     * 会话记忆：路由带 sessionId 说明是从「历史对话」进来的，恢复原会话；
     * 否则按当前任务新开一条（从帖子 / 用户页进入 AI 就是一次新对话，与改造前心智一致）。
     */
    if (sessionId.length > 0) {
      this.restoreSession(sessionId)
    } else {
      this.beginNewSession()
    }
    // 未登录时站内工具全部不可用，必须显式告知；缺搜索服务等配置在工具声明面板里展示，
    // 不在这里反复 toast，避免每次进入对话页都打扰。
    if (!appStore.auth.isAuthenticated) {
      appStore.showToast('未登录：站内工具不可用')
    }
    if (this.initialPrompt.length > 0) {
      this.sendMessage(this.initialPrompt)
    }
  }

  aboutToDisappear(): void {
    /*
     * 先落盘再作废页面作用域：scope.end() 之后正在跑的请求会被判为过期，
     * 其 finally 分支不再写会话，所以这一行是"离开页面必存"的最后一道。
     */
    this.persistSession()
    this.scope.end()
    // 中断仍在进行中的 AI 流式请求，避免网络与解析资源空耗
    this.requestCanceller.cancel()
    this.isSending = false
    this.resetStreamingState()
  }

  /**
   * 页面构建完成且可见时触发，确保聊天内容滚动到底部。
   */
  onPageShow(): void {
    this.scrollToBottom()
  }

  // ============================================================
  // 会话记忆
  // ============================================================

  /**
   * 开启一条新会话（不落盘；首次产生消息时由 {@link persistSession} 保存）。
   *
   * 会话归属由当前任务决定：任务切换 / 清空对话都会走这里，保证"一个任务的一条对话线"
   * 在历史列表里可辨认。
   */
  private beginNewSession(): void {
    const presetId: string = this.preset !== null ? this.preset.id : ''
    const presetName: string = this.preset !== null ? this.preset.name : ''
    /* 新会话不继承上一个会话的"最近读过"：否则 get_context 会把别的会话的资料报给模型 */
    this.taskContext.recentReads = []
    this.session = appStore.createAiSession(presetId, presetName)
  }

  /**
   * 恢复一条历史会话。
   *
   * 任务以**会话记录**为准而不是路由参数：任务可能已经被删除，此时回落自由对话，
   * 但对话内容照常可读——记忆不该因为任务被删而消失。
   *
   * @param sessionId - 会话 ID
   */
  private restoreSession(sessionId: string): void {
    const restored: AiSession | null = appStore.getAiSession(sessionId)
    if (restored === null) {
      this.beginNewSession()
      appStore.showToast('该会话已不存在')
      return
    }
    this.session = restored
    /* 恢复会话时先清空上一个会话的"最近读过"，再由本会话最后一轮证据回填 */
    this.taskContext.recentReads = []
    const preset: AiAgentPreset | null = restored.presetId.length > 0
      ? appStore.settingsStore.getAiPreset(restored.presetId)
      : null
    if (preset !== null) {
      this.applyPresetById(preset.id, false)
    } else {
      this.applyPresetById('', false)
    }
    this.title = preset !== null ? preset.name : 'AI 助手'
    this.bubbles = this.buildBubblesFromSession(restored)
    /*
     * 从最近一轮的助手消息里恢复"读过什么"：恢复后第一次追问细节时，
     * get_context 就能告诉模型该重新读哪篇帖子，而不是让它对着历史文本猜。
     */
    for (let i: number = restored.messages.length - 1; i >= 0; i--) {
      if (restored.messages[i].role === AI_SESSION_ROLE_ASSISTANT &&
        restored.messages[i].toolNotes.length > 0) {
        this.taskContext.recentReads = restored.messages[i].toolNotes
        break
      }
    }
    this.resetStreamingState()
    this.showHistory = false
    setTimeout((): void => {
      this.scrollToBottom()
    }, 0)
  }

  /**
   * 把持久化的消息还原成气泡。
   *
   * 恢复出来的气泡没有实时工具时间线（那些对象只存在于一次运行内），
   * 依据信息改由 `evidence` 承担，见 {@link ChatBubble.evidence}。
   *
   * @param session - 会话
   * @returns 气泡数组
   */
  private buildBubblesFromSession(session: AiSession): ChatBubble[] {
    const bubbles: ChatBubble[] = []
    for (let i: number = 0; i < session.messages.length; i++) {
      const message: AiSessionMessage = session.messages[i]
      const bubble: ChatBubble = new ChatBubble(message.role, message.content, false)
      for (let j: number = 0; j < message.toolNotes.length; j++) {
        bubble.evidence.push(message.toolNotes[j])
      }
      bubbles.push(bubble)
    }
    return bubbles
  }

  /**
   * 把当前气泡落盘为会话记忆。
   *
   * 只写"真实的对话"：失败气泡、被停止的半截回答、本机兜底文案都不是模型产出，
   * 写进去会让下一轮的上下文出现"AI 说过但其实是客户端提示"的伪事实。
   */
  private persistSession(): void {
    if (this.session === null) {
      return
    }
    const messages: AiSessionMessage[] = []
    const now: number = Date.now()
    for (let i: number = 0; i < this.bubbles.length; i++) {
      const bubble: ChatBubble = this.bubbles[i]
      if (bubble.content.trim().length === 0) {
        continue
      }
      if (bubble.role === AI_SESSION_ROLE_USER) {
        messages.push(this.toSessionMessage(AI_SESSION_ROLE_USER, bubble.content, [], now))
        continue
      }
      if (bubble.isStreaming || bubble.failed || bubble.stopped || bubble.localOnly) {
        continue
      }
      messages.push(this.toSessionMessage(AI_SESSION_ROLE_ASSISTANT, bubble.content, bubble.evidence, now))
    }
    if (messages.length === 0) {
      return
    }
    this.session.messages = messages
    this.session.presetId = this.preset !== null ? this.preset.id : ''
    this.session.presetName = this.preset !== null ? this.preset.name : ''
    appStore.saveAiSession(this.session)
  }

  /**
   * 构造一条待持久化的消息。
   *
   * @param role - 角色
   * @param content - 正文
   * @param notes - 工具证据行（仅 assistant）
   * @param createdAt - 时间戳
   * @returns 消息
   */
  private toSessionMessage(role: string, content: string, notes: string[],
    createdAt: number): AiSessionMessage {
    const message: AiSessionMessage = new AiSessionMessage()
    message.role = role
    message.content = content
    message.createdAt = createdAt
    for (let i: number = 0; i < notes.length && i < MAX_AI_SESSION_TOOL_NOTES; i++) {
      message.toolNotes.push(notes[i])
    }
    return message
  }

  /**
   * 本轮工具调用的可读摘要（用于恢复会话后展示依据）。
   *
   * @param invocations - 工具时间线
   * @returns 摘要行
   */
  private buildEvidenceLines(invocations: AiToolInvocation[]): string[] {
    const lines: string[] = []
    for (let i: number = 0; i < invocations.length; i++) {
      if (lines.length >= MAX_AI_SESSION_TOOL_NOTES) {
        break
      }
      const invocation: AiToolInvocation = invocations[i]
      /* 只记成功的：失败调用不是"读过的资料"，留着会让下一轮误以为拿到过数据 */
      if (invocation.status !== 'success') {
        continue
      }
      let line: string = invocation.displayName
      const preview: string = this.toolSummaryText(invocation)
      if (preview.length > 0) {
        line += ' · ' + preview
      }
      if (invocation.count > 0) {
        line += ' · ' + invocation.count.toString() + ' 条'
      }
      lines.push(line)
    }
    return lines
  }

  /**
   * 把本轮工具证据写进"本会话最近读过的资料"，供 `get_context` 展示。
   *
   * 为什么走工具而不是 system：这段内容每轮都变，拼进 system 会让前缀缓存整段失效
   * （`docs/AI_AGENT_REDESIGN.md` §8.2）。模型追问细节时，get_context 会告诉它
   * "刚才读过什么"，它据此重新调用工具取原文即可命中客户端结果缓存。
   *
   * @param invocations - 工具时间线
   */
  private syncRecentReads(invocations: AiToolInvocation[]): void {
    const lines: string[] = this.buildEvidenceLines(invocations)
    if (lines.length === 0) {
      return
    }
    this.taskContext.recentReads = lines
  }

  /** 打开历史对话面板并刷新列表。 */
  private openHistory(): void {
    this.showTaskPicker = false
    this.historySessions = appStore.listAiSessions()
    this.showHistory = true
  }

  /**
   * 删除一条历史会话。
   *
   * 删的若是当前会话，连带清空屏幕并新开一条：否则用户会看到"内容还在、
   * 下次保存又冒出来"的幽灵记录。
   *
   * @param sessionId - 会话 ID
   */
  private removeHistorySession(sessionId: string): void {
    appStore.deleteAiSession(sessionId)
    if (this.session !== null && this.session.id === sessionId) {
      this.session = null
      this.bubbles = []
      this.toolInvocations = []
      this.beginNewSession()
    }
    this.historySessions = appStore.listAiSessions()
    appStore.showToast('已删除该对话')
  }

  /** 清空本机保存的全部对话记录（确认框回调）。 */
  private clearAllHistory(): void {
    appStore.clearAiSessions()
    this.historySessions = []
    this.session = null
    this.bubbles = []
    this.toolInvocations = []
    this.beginNewSession()
    this.showHistory = false
    appStore.showToast('已清空对话记录')
  }

  // ============================================================
  // 任务
  // ============================================================

  /**
   * 按 ID 应用任务。
   *
   * @param presetId - 任务 ID
   * @param clearBubbles - 是否清空当前对话
   */
  private applyPresetById(presetId: string, clearBubbles: boolean): void {
    const preset: AiAgentPreset | null = appStore.settingsStore.getAiPreset(presetId)
    this.preset = preset
    if (preset === null) {
      this.taskName = ''
      this.taskDescription = ''
      this.taskToolsHint = ''
      this.refreshToolSummaries()
      return
    }
    this.taskName = preset.name
    this.taskDescription = preset.description
    this.taskToolsHint = this.describePresetTools(preset)
    if (this.title.length === 0 || this.title === 'AI 助手') {
      this.title = preset.name
    }
    if (clearBubbles) {
      this.bubbles = []
      this.toolInvocations = []
    }
    this.refreshToolSummaries()
  }

  /**
   * 重新计算当前任务范围内的工具可用性。
   *
   * 这是「工具声明」在 UI 侧的可视化：用户能看到这一轮对话到底有哪些工具、
   * 哪些因为未登录 / 未配置搜索服务而不可用。
   */
  private refreshToolSummaries(): void {
    const ready: string[] = getReadyToolNames(this.preset, this.taskContext)
    const list: AiToolSummary[] = []
    for (let i: number = 0; i < AI_TOOL_CATALOG.length; i++) {
      const meta: AiToolMeta = AI_TOOL_CATALOG[i]
      if (!appStore.settingsStore.isAiToolEnabled(meta.name)) {
        continue
      }
      if (!presetAllowsTool(this.preset, meta.name)) {
        continue
      }
      const item: AiToolSummary = new AiToolSummary()
      item.name = meta.name
      item.title = meta.title
      item.ready = ready.indexOf(meta.name) >= 0
      item.reason = item.ready ? '' : this.toolUnavailableReason(meta)
      list.push(item)
    }
    this.toolSummaries = list
  }

  /**
   * 计算单个工具不可用的原因。
   *
   * @param meta - 工具元数据
   * @returns 原因文案
   */
  private toolUnavailableReason(meta: AiToolMeta): string {
    if (meta.requires === TOOL_REQUIRES_LOGIN) {
      return '未登录'
    }
    const search: AiSearchProfile | null = appStore.settingsStore.getActiveAiSearchProfile()
    if (search === null) {
      return '未配置搜索服务'
    }
    const provider: AiSearchProvider = aiSearchProviderRegistry.get(search.providerKind)
    return provider.isAvailable(search) ? '暂不可用' : '缺少搜索密钥'
  }

  /**
   * 任务工具说明文案。
   *
   * @param preset - 任务
   * @returns 说明
   */
  private describePresetTools(preset: AiAgentPreset): string {
    const names: string[] = presetToolNames(preset)
    if (preset.tools.length === 0) {
      return '使用全部已启用工具'
    }
    if (names.length === 0) {
      return '未指定有效工具'
    }
    const titles: string[] = []
    for (let i: number = 0; i < preset.tools.length; i++) {
      titles.push(aiToolTitle(preset.tools[i]))
    }
    return titles.join('、')
  }

  /**
   * 切换任务。
   *
   * @param preset - 目标任务
   */
  private switchPreset(preset: AiAgentPreset): void {
    this.showTaskPicker = false
    if (this.preset !== null && this.preset.id === preset.id) {
      return
    }
    /* 先落盘旧会话：此刻 this.preset 还是旧任务，任务名快照才正确 */
    this.persistSession()
    this.applyPresetById(preset.id, true)
    this.beginNewSession()
    appStore.showToast('已切换到「' + preset.name + '」')
  }

  /**
   * 切回自由对话（不使用任何任务）。
   */
  private switchToFreeChat(): void {
    this.showTaskPicker = false
    this.persistSession()
    this.preset = null
    this.taskName = ''
    this.taskDescription = ''
    this.taskToolsHint = ''
    this.title = 'AI 助手'
    this.bubbles = []
    this.toolInvocations = []
    this.refreshToolSummaries()
    this.beginNewSession()
  }

  // ============================================================
  // 对话
  // ============================================================

  /**
   * 发送一条用户消息并获取 AI 回复。
   *
   * @param text - 用户输入的文本
   */
  private async sendMessage(text: string): Promise<void> {
    if (text.trim().length === 0 || this.isSending) {
      return
    }
    const userBubble: ChatBubble = new ChatBubble('user', text, false)
    this.bubbles.push(userBubble)
    this.inputText = ''
    await this.requestAnswer()
  }

  /**
   * 重新生成：移除尾部 AI 气泡后，用同一段历史重新请求。
   */
  private async regenerate(): Promise<void> {
    if (this.isSending) {
      return
    }
    if (this.bubbles.length === 0) {
      return
    }
    const lastIndex: number = this.bubbles.length - 1
    if (this.bubbles[lastIndex].role !== 'assistant') {
      return
    }
    // 只移除最后一条 AI 气泡：按钮只在最后一条显示，避免误删历史
    this.bubbles.pop()
    await this.requestAnswer()
  }

  /**
   * 发起一次 AI 请求（调用方负责维护 bubbles 中的用户消息）。
   */
  private async requestAnswer(): Promise<void> {
    if (this.isSending) {
      return
    }
    const requestId: number = this.scope.begin()
    this.isSending = true
    this.userStopped = false
    this.resetStreamingState()
    this.requestCanceller = new RequestCanceller()

    const history: ChatMessage[] = this.buildHistory()
    /*
     * 会话级压缩记忆：把上一次压缩的成果带上，服务层能直接复用就不必重新调模型。
     * 记忆失效（历史前缀变了）时服务层会自动重算，这里只负责搬运。
     */
    const memory: AiConversationMemory = this.currentMemory()

    // 延迟到下一帧渲染完成后滚动，避免在旧内容上滚动
    setTimeout((): void => {
      if (this.isActiveRequest(requestId)) {
        this.scrollToBottom()
      }
    }, 0)

    const toolCallback: ToolInvocationCallback = (invocations: AiToolInvocation[]): void => {
      if (!this.isActiveRequest(requestId)) {
        return
      }
      this.toolInvocations = invocations
    }

    try {
      const result: AiChatResult = await chatCompleteWithActiveAiStream(
        history,
        (chunk: string): void => {
          if (!this.isActiveRequest(requestId)) {
            return
          }
          this.appendStreamingChunk(chunk)
        },
        (status: string): void => {
          if (!this.isActiveRequest(requestId)) {
            return
          }
          this.aiStatus = status
        },
        toolCallback,
        this.requestCanceller,
        this.preset,
        this.taskContext,
        memory
      )
      if (!this.isActiveRequest(requestId)) {
        return
      }
      // 流式完成 — 强制同步缓冲到状态，避免添加气泡前闪现「思考中」帧
      this.flushStreamingText()
      const finalText: string = result.text
      /*
       * 客户端提示与模型正文分离：提示只用于当轮渲染，不写入 content，
       * 因此不会进入会话持久化、也不会在下一轮作为 assistant 历史回传。
       */
      let notice: string = ''
      if (result.truncated) {
        notice += '\n\n⚠️ 回答已达模型输出上限被截断，可精简对话上下文或更换支持更长输出的模型后重试'
      }
      if (result.hitStepLimit) {
        notice += '\n\n⚠️ 已达到工具调用轮数上限并强制收尾，可提高「Agent 轮数」或拆分问题后重试'
      }
      if (result.hitToolBudget) {
        notice += '\n\n⚠️ 本次运行的取数次数已达上限并提前收尾（防止触发论坛频率限制），' +
          '可把问题拆小后重试，或稍后再问'
      }
      if (result.hitContextBudget) {
        notice += '\n\n⚠️ 本轮上下文预算已满，部分取数未执行；' +
          '已读到的内容仍在回答依据里，需要更完整的数据时请把问题拆小后重试'
      }
      if (result.recoveredFromOverflow) {
        notice += '\n\nℹ️ 本次输入超出模型窗口，客户端已压缩较早对话后重试成功；' +
          '个别早期细节可能不在上下文里，需要时可重新提问'
      }
      const aiBubble: ChatBubble = new ChatBubble('assistant', finalText, false)
      aiBubble.notice = notice
      aiBubble.toolInvocations = result.toolInvocations
      aiBubble.sources = result.sources
      aiBubble.cards = result.cards
      aiBubble.localOnly = result.localFallback
      aiBubble.evidence = this.buildEvidenceLines(result.toolInvocations)
      this.bubbles.push(aiBubble)
      /* 供 get_context 展示"本会话最近读过什么"：用户追问细节时模型据此重新取原文 */
      this.syncRecentReads(result.toolInvocations)
      /* 记忆用量回执：让"它怎么忘了"从黑箱变成可解释的产品行为 */
      this.applyContextUsage(result.contextUsage)
      /* 压缩记忆写回会话：下一轮与下次进页面都能直接复用，不必重新摘要 */
      this.applyConversationMemory(result.memory)
    } catch (err) {
      /* 失败 / 停止的轮次没有有效占用：清掉上一轮的百分比，避免被误读成本轮 */
      this.memoryText = ''
      this.memoryRatio = 0
      if (!this.isActiveRequest(requestId)) {
        return
      }
      if (this.userStopped) {
        // 用户主动停止：用完整缓冲而非已刷新快照，避免丢掉最后 30-200ms 的增量
        const partial: string = this.streamBuffer.trim()
        const stoppedBubble: ChatBubble = new ChatBubble(
          'assistant', partial.length > 0 ? partial : '已停止生成', false)
        stoppedBubble.stopped = true
        stoppedBubble.toolInvocations = this.toolInvocations
        stoppedBubble.evidence = this.buildEvidenceLines(this.toolInvocations)
        this.bubbles.push(stoppedBubble)
        return
      }
      const e: Error = err as Error
      const errorText: string = formatAiCompletionError(e)
      const aiBubble: ChatBubble = new ChatBubble('assistant', errorText, false)
      aiBubble.failed = true
      aiBubble.localOnly = true
      this.bubbles.push(aiBubble)
    } finally {
      if (this.isActiveRequest(requestId)) {
        this.resetStreamingState()
        this.isSending = false
        /* 每轮结束即落盘：进程被杀 / 用户直接划掉应用也不会丢掉刚聊完的这一轮 */
        this.persistSession()
        setTimeout((): void => {
          if (this.isActiveRequest(requestId)) {
            this.scrollToBottom()
          }
        }, 0)
      }
    }
  }

  /**
   * 取当前会话的压缩记忆。
   *
   * @returns 记忆快照（无会话时为空记忆）
   */
  private currentMemory(): AiConversationMemory {
    const memory: AiConversationMemory = new AiConversationMemory()
    if (this.session !== null) {
      memory.digest = this.session.digest
      memory.coveredCount = this.session.digestCoveredCount
      memory.fingerprint = this.session.digestFingerprint
    }
    return memory
  }

  /**
   * 把服务层返回的压缩记忆写回会话。
   *
   * 空摘要不写：那是一次失败压缩的回执，写回会把已有记忆覆盖成空。
   *
   * @param memory - 服务层更新后的记忆
   */
  private applyConversationMemory(memory: AiConversationMemory): void {
    if (this.session === null || memory.digest.length === 0) {
      return
    }
    this.session.digest = memory.digest
    this.session.digestCoveredCount = memory.coveredCount
    this.session.digestFingerprint = memory.fingerprint
  }

  /**
   * 更新输入栏上方的「记忆用量」提示。
   *
   * 用产品语言而不是 token 数字：普通用户关心的是"还剩多少记忆、有没有被压缩"，
   * 而不是精确的 token 数（估算值本身也不精确，报出来反而招致质疑）。
   *
   * @param usage - 本次请求的上下文占用
   */
  private applyContextUsage(usage: ContextUsage): void {
    if (usage.triggerTokens <= 0) {
      this.memoryRatio = 0
      this.memoryText = ''
      return
    }
    const ratio: number = usage.ratio()
    const percent: number = Math.round(ratio * 100)
    /* 分母是「压缩触发阈值」：38% 表示"离压缩还有 62%"，而不是"用了窗口的 38%" */
    const parts: string[] = ['上下文 ' + percent.toString() + '%']
    if (usage.historyTruncated && usage.foldedTurns > 0) {
      parts.push('较早 ' + usage.foldedTurns.toString() + ' 轮已压缩')
    } else if (ratio >= 0.85) {
      parts.push('接近上限，下次会压缩较早对话')
    }
    if (usage.toolCompressed) {
      parts.push('部分资料已压缩')
    }
    /*
     * 前缀缓存命中率：这是"历史是否只追加、system / tools 是否稳定"的体温计。
     * 只在服务端真的返回用量时展示——没有数据时显示 0% 会误导。
     */
    const cacheRatio: number = usage.cacheHitRatio()
    if (cacheRatio >= 0) {
      parts.push('缓存 ' + Math.round(cacheRatio * 100).toString() + '%')
    }
    this.memoryRatio = ratio
    this.memoryText = parts.join(' · ')
  }

  /**
   * 停止当前生成。
   */
  private stopGenerating(): void {
    if (!this.isSending) {
      return
    }
    this.userStopped = true
    this.requestCanceller.cancel()
  }

  /**
   * 判断指定请求是否仍允许更新页面状态。
   *
   * @param requestId - 会话代际
   * @returns true 表示请求仍有效
   */
  private isActiveRequest(requestId: number): boolean {
    return this.scope.isActive(requestId)
  }

  /**
   * 追加 AI 流式文本增量并安排一次自适应低频 UI 刷新。
   *
   * @param chunk - 本次收到的文本增量
   */
  private appendStreamingChunk(chunk: string): void {
    if (chunk.length === 0) {
      return
    }
    this.streamBuffer += chunk

    // 自适应调整刷新间隔：chunk 密集到达时缩短间隔以提升流畅度
    const now: number = Date.now()
    if (this.lastChunkTimeMs > 0) {
      const gap: number = now - this.lastChunkTimeMs
      if (gap < CHUNK_BURST_THRESHOLD_MS) {
        this.adaptiveFlushMs = Math.max(MIN_FLUSH_INTERVAL_MS, Math.floor(this.adaptiveFlushMs * FLUSH_DECAY_RATE))
      } else if (gap > CHUNK_SPARSE_THRESHOLD_MS) {
        this.adaptiveFlushMs = Math.min(MAX_FLUSH_INTERVAL_MS, this.adaptiveFlushMs + FLUSH_IDLE_INCREASE)
      }
    }
    this.lastChunkTimeMs = now

    this.scheduleStreamingFlush()
  }

  /**
   * 安排流式文本刷新，避免每个网络 chunk 都触发 ArkUI 重建。
   */
  private scheduleStreamingFlush(): void {
    if (this.streamFlushTimer >= 0) {
      return
    }
    this.streamFlushTimer = setTimeout((): void => {
      this.streamFlushTimer = -1
      if (!this.scope.isAlive()) {
        return
      }
      this.flushStreamingText()
    }, this.adaptiveFlushMs)
  }

  /**
   * 将普通字段缓冲同步到响应式状态。
   */
  private flushStreamingText(): void {
    if (this.streamingText === this.streamBuffer) {
      return
    }
    this.streamingText = this.streamBuffer
    this.scheduleStreamingScroll()
  }

  /**
   * 清理尚未执行的流式刷新定时器。
   */
  private clearStreamingFlushTimer(): void {
    if (this.streamFlushTimer < 0) {
      return
    }
    clearTimeout(this.streamFlushTimer)
    this.streamFlushTimer = -1
  }

  /**
   * 安排一次流式输出滚动，合并同一帧内的重复滚动请求。
   */
  private scheduleStreamingScroll(): void {
    if (this.streamScrollTimer >= 0) {
      return
    }
    this.streamScrollTimer = setTimeout((): void => {
      this.streamScrollTimer = -1
      if (!this.scope.isAlive()) {
        return
      }
      this.scrollToBottom()
    }, 0)
  }

  /**
   * 清理尚未执行的流式滚动定时器。
   */
  private clearStreamingScrollTimer(): void {
    if (this.streamScrollTimer < 0) {
      return
    }
    clearTimeout(this.streamScrollTimer)
    this.streamScrollTimer = -1
  }

  /**
   * 重置流式输出状态与缓冲。
   */
  private resetStreamingState(): void {
    this.clearStreamingFlushTimer()
    this.clearStreamingScrollTimer()
    this.streamBuffer = ''
    this.streamingText = ''
    this.aiStatus = ''
    this.toolInvocations = []
    this.lastChunkTimeMs = 0
    this.adaptiveFlushMs = DEFAULT_FLUSH_INTERVAL_MS
  }

  /**
   * 从已完成的对话气泡中构建 ChatMessage 数组。
   *
   * System Prompt 与上下文说明由服务层按任务统一注入，页面只回传对话本身。
   *
   * @returns API 调用的对话历史
   */
  private buildHistory(): ChatMessage[] {
    const messages: ChatMessage[] = []
    for (let i: number = 0; i < this.bubbles.length; i++) {
      const b: ChatBubble = this.bubbles[i]
      if (b.role === 'user') {
        messages.push(new ChatMessage('user', b.content))
      } else if (b.role === 'assistant' && !b.isStreaming && b.content.length > 0 &&
        !b.failed && !b.stopped && !b.localOnly) {
        messages.push(new ChatMessage('assistant', b.content))
      }
    }
    return messages
  }

  /** 滚动到底部（用于页面展示、新消息发送等需要强制滚动的场景）。 */
  private scrollToBottom(): void {
    this.scroller.scrollEdge(Edge.Bottom, { velocity: 10000 })
  }

  /**
   * 复制文本到剪贴板。
   *
   * @param text - 待复制文本
   */
  private copyText(text: string): void {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        appStore.showToast('已复制')
      }).catch((): void => {
        appStore.showToast('复制失败')
      })
    } catch (e) {
      appStore.showToast('复制失败')
    }
  }

  /**
   * 用系统浏览器打开外部链接。
   *
   * @param href - 链接地址
   */
  private openExternalLink(href: string): void {
    if (href.length === 0) {
      return
    }
    const hostContext: Context | undefined = this.getUIContext().getHostContext()
    if (hostContext !== undefined) {
      openSystemLink(href, hostContext as common.UIAbilityContext)
    }
  }

  /**
   * 打开结果卡片对应的原生页面。
   *
   * 对话页是 router 页面，原生页面在 activity 栈里；先压栈再退出对话页，
   * 用户返回时直接落在目标页面上。
   *
   * @param card - 卡片
   */
  private openCard(card: AiToolCard): void {
    let screen: Screen | null = null
    try {
      const params: Record<string, string> = JSON.parse(card.params) as Record<string, string>
      if (card.route === 'thread') {
        const tid: string = params['tid'] ?? ''
        if (tid.length > 0) {
          // 通知卡片会带 pid / page：落到对应楼层而不是帖子首页
          const pid: string = params['pid'] ?? ''
          const page: number = Number(params['page'] ?? '1')
          screen = Screen.thread(tid, Number.isFinite(page) && page > 0 ? page : 1, pid)
        }
      } else if (card.route === 'profile') {
        const uid: string = params['uid'] ?? ''
        if (uid.length > 0) {
          screen = Screen.profile(uid)
        }
      } else if (card.route === 'topicList') {
        const name: string = params['name'] ?? ''
        const fid: number = Number(params['fid'] ?? '0')
        screen = Screen.topicList(name, fid)
      } else if (card.route === 'message') {
        const mid: string = params['mid'] ?? ''
        if (mid.length > 0) {
          screen = Screen.messageDetail(mid)
        }
      }
    } catch (e) {
      return
    }
    if (screen === null) {
      return
    }
    routerStore.navigateActivity(screen)
    this.getUIContext().getRouter().back()
  }

  /**
   * 判断某条气泡是否需要展示「重试」。
   *
   * @param bubble - 气泡
   * @returns true 表示可重试
   */
  private canRetry(bubble: ChatBubble): boolean {
    if (this.isSending) {
      return false
    }
    if (bubble.role !== 'assistant') {
      return false
    }
    // 只有最后一条 AI 气泡可以重试：regenerate 只弹出尾部气泡，
    // 中段气泡显示「重新生成」会与点击后的实际行为不一致。
    const lastIndex: number = this.bubbles.length - 1
    return lastIndex >= 0 && this.bubbles[lastIndex].id === bubble.id
  }

  build() {
    Stack() {
      Column() {
        this.RenderTaskBar()

        Scroll(this.scroller) {
          Column() {
            if (this.bubbles.length === 0 && !this.isSending) {
              this.RenderWelcome()
            }

            ForEach(this.bubbles, (bubble: ChatBubble) => {
              this.RenderBubble(bubble)
            }, (bubble: ChatBubble) => bubble.id)

            if (this.isSending) {
              this.RenderStreamingBubble()
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .align(Alignment.TopStart)

        this.RenderInputBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(AppColors.bg)

      PanelNavBar({
        title: this.title,
        showBack: true,
        rightIcon: $r('app.media.icon_ai_settings'),
        rightIconAccessibilityText: '切换 AI 任务',
        onRightClick: (): void => {
          this.showHistory = false
          this.showTaskPicker = true
        },
        secondaryRightIcon: $r('app.media.icon_clock'),
        secondaryRightIconAccessibilityText: '历史对话',
        onSecondaryRightClick: (): void => {
          this.openHistory()
        },
        scrollEffectProgress: this.titleScrollEffectProgress,
        onBack: (): void => { this.getUIContext().getRouter().back() }
      })
        .width('100%')
        .position({ x: 0, y: 0 })

      if (this.showTaskPicker) {
        this.RenderTaskPicker()
      }

      if (this.showHistory) {
        this.RenderHistoryPicker()
      }
    }
    .width('100%')
    .height('100%')
  }

  // ============================================================
  // 任务栏 / 任务选择 / 空状态
  // ============================================================

  /** 任务信息条（标题栏下方，固定不滚动）。 */
  @Builder
  RenderTaskBar() {
    Row() {
      Image(this.taskName.length > 0 ? this.presetIcon() : $r('app.media.icon_ai'))
        .width(14)
        .height(14)
        .fillColor(AppColors.primary)
      Text(this.taskName.length > 0 ? this.taskName : '自由对话')
        .fontSize(12)
        .fontColor(AppColors.textPrimary)
        .fontWeight(FontWeight.Medium)
        .margin({ left: 6 })
      Text(this.taskName.length > 0 ? this.taskToolsHint : '全部已启用工具')
        .fontSize(11)
        .fontColor(AppColors.textTertiary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ left: 8 })
      Text('切换')
        .fontSize(11)
        .fontColor(AppColors.primary)
        .padding({ left: 8, right: 4, top: 4, bottom: 4 })
        .onClick((): void => {
          this.showTaskPicker = true
        })
    }
    .width('100%')
    .height(32)
    .margin({ top: this.statusBarHeight + NAV_BAR_H })
    .padding({ left: 16, right: 12 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(AppColors.bgSecondary)
  }

  /** 空状态：任务说明 + 快捷任务。 */
  @Builder
  RenderWelcome() {
    Column() {
      Image(this.preset !== null ? this.presetIcon() : $r('app.media.icon_ai'))
        .width(40)
        .height(40)
        .fillColor(AppColors.primary)
        .margin({ top: 24, bottom: 10 })

      Text(this.taskName.length > 0 ? this.taskName : 'AI 助手')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppColors.textPrimary)

      Text(this.taskDescription.length > 0 ? this.taskDescription :
        '可以自由提问，也可以选择下面的任务让 AI 按预设方式工作')
        .fontSize(12)
        .fontColor(AppColors.textTertiary)
        .lineHeight(18)
        .textAlign(TextAlign.Center)
        .margin({ top: 6, left: 24, right: 24 })

      if (this.taskContext.tid.length > 0 || this.taskContext.uid.length > 0 ||
        this.taskContext.fid.length > 0) {
        Text('已带入当前页面上下文')
          .fontSize(11)
          .fontColor(AppColors.primary)
          .margin({ top: 8 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ bottom: 8 })
  }

  /** 任务选择面板。 */
  @Builder
  RenderTaskPicker() {
    Column() {
      Column()
        .width('100%')
        .layoutWeight(1)
        .onClick((): void => {
          this.showTaskPicker = false
        })

      Column() {
        Row() {
          Text('选择 AI 任务')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppColors.textPrimary)
            .layoutWeight(1)
          Text('关闭')
            .fontSize(13)
            .fontColor(AppColors.textSecondary)
            .padding({ left: 8, right: 4, top: 4, bottom: 4 })
            .onClick((): void => {
              this.showTaskPicker = false
            })
        }
        .width('100%')
        .padding({ left: 20, right: 16, top: 16, bottom: 8 })

        Scroll() {
          Column() {
            Row() {
              Column() {
                Text('自由对话')
                  .fontSize(14)
                  .fontColor(this.preset === null ? AppColors.primary : AppColors.textPrimary)
                  .fontWeight(this.preset === null ? FontWeight.Medium : FontWeight.Normal)
                Text('不限定角色与工具，直接提问')
                  .fontSize(11)
                  .fontColor(AppColors.textTertiary)
                  .margin({ top: 2 })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (this.preset === null) {
                Text('✓')
                  .fontSize(14)
                  .fontColor(AppColors.primary)
              }
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 12, bottom: 12 })
            .borderRadius(10)
            .backgroundColor(this.preset === null ? AppColors.bgTertiary : Color.Transparent)
            .margin({ top: 4 })
            .onClick((): void => {
              this.switchToFreeChat()
            })

            ForEach(this.tasks, (preset: AiAgentPreset) => {
              Row() {
                Column() {
                  Text(preset.name)
                    .fontSize(14)
                    .fontColor(this.isCurrentPreset(preset) ? AppColors.primary : AppColors.textPrimary)
                    .fontWeight(this.isCurrentPreset(preset) ? FontWeight.Medium : FontWeight.Normal)
                  if (preset.description.length > 0) {
                    Text(preset.description)
                      .fontSize(11)
                      .fontColor(AppColors.textTertiary)
                      .lineHeight(16)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 2 })
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.isCurrentPreset(preset)) {
                  Text('✓')
                    .fontSize(14)
                    .fontColor(AppColors.primary)
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 12, bottom: 12 })
              .borderRadius(10)
              .backgroundColor(this.isCurrentPreset(preset) ? AppColors.bgTertiary : Color.Transparent)
              .margin({ top: 4 })
              .onClick((): void => {
                this.switchPreset(preset)
              })
            }, (preset: AiAgentPreset): string => preset.id + '|' +
              (this.isCurrentPreset(preset) ? '1' : '0'))

            // 工具声明：这一轮对话实际能用 / 不能用的工具
            Column() {
              Row() {
                Text('本次可用工具（' + this.readyToolCount().toString() + '/' +
                  this.toolSummaries.length.toString() + '）')
                  .fontSize(13)
                  .fontColor(AppColors.textSecondary)
                  .layoutWeight(1)
                Text('去配置')
                  .fontSize(11)
                  .fontColor(AppColors.primary)
                  .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                  .onClick((): void => {
                    this.showTaskPicker = false
                    routerStore.navigateActivity(Screen.aiSettings())
                  })
              }
              .width('100%')
              .margin({ top: 16, bottom: 6 })

              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.toolSummaries, (tool: AiToolSummary) => {
                  Row() {
                    Text(tool.ready ? '✓ ' : '× ')
                      .fontSize(11)
                      .fontColor(tool.ready ? AppColors.success : AppColors.destructive)
                    Text(tool.title)
                      .fontSize(11)
                      .fontColor(tool.ready ? AppColors.textPrimary : AppColors.textTertiary)
                    if (tool.reason.length > 0) {
                      Text(' · ' + tool.reason)
                        .fontSize(10)
                        .fontColor(AppColors.destructive)
                    }
                  }
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .backgroundColor(AppColors.bgSecondary)
                  .borderRadius(10)
                  .margin({ right: 6, bottom: 6 })
                }, (tool: AiToolSummary): string => tool.name + '_' + (tool.ready ? '1' : '0'))
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 12, right: 12 })
          }
          .width('100%')
          .padding({ left: 12, right: 12, bottom: 16 })
        }
        .width('100%')
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .backgroundColor(AppColors.bgSecondary)
      .borderRadius({ topLeft: 20, topRight: 20 })
      .padding({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#66000000')
  }

  /**
   * 历史对话面板。
   *
   * 与任务面板同构（底部抽屉 + 点空白关闭），但遮罩改用统一资源 `UIMaterialManager.scrim`：
   * 页面级浮层的遮罩只有一个来源，业务代码不再自取 `#66000000`。
   */
  @Builder
  RenderHistoryPicker() {
    Column() {
      Column()
        .width('100%')
        .layoutWeight(1)
        .onClick((): void => {
          this.showHistory = false
        })

      Column() {
        Row() {
          Text('历史对话')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppColors.textPrimary)
            .layoutWeight(1)
          Text('关闭')
            .fontSize(13)
            .fontColor(AppColors.textSecondary)
            .padding({ left: 8, right: 4, top: 4, bottom: 4 })
            .onClick((): void => {
              this.showHistory = false
            })
        }
        .width('100%')
        .padding({ left: 20, right: 16, top: 16, bottom: 8 })

        Scroll() {
          Column() {
            /* 新对话：先把当前会话落盘，再清屏开一条新的 */
            Row() {
              Image($r('app.media.icon_nav_add'))
                .width(15)
                .height(15)
                .fillColor(AppColors.primary)
              Text('开始新对话')
                .fontSize(14)
                .fontColor(AppColors.primary)
                .margin({ left: 8 })
              Blank()
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 12, bottom: 12 })
            .borderRadius(10)
            .backgroundColor(AppColors.bgTertiary)
            .onClick((): void => {
              this.showHistory = false
              this.persistSession()
              this.bubbles = []
              this.toolInvocations = []
              this.beginNewSession()
            })

            if (this.historySessions.length === 0) {
              Text('还没有保存的对话。对话内容会自动保存在本机，退出后可从这里继续。')
                .fontSize(12)
                .fontColor(AppColors.textTertiary)
                .lineHeight(18)
                .margin({ top: 16, left: 12, right: 12 })
            }

            ForEach(this.historySessions, (session: AiSession) => {
              Row() {
                Column() {
                  Text(session.title.length > 0 ? session.title : '未命名对话')
                    .fontSize(14)
                    .fontColor(this.isCurrentSession(session) ? AppColors.primary : AppColors.textPrimary)
                    .fontWeight(this.isCurrentSession(session) ? FontWeight.Medium : FontWeight.Normal)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(sessionSubtitle(session) + ' · ' + formatAiSessionTime(session.updatedAt))
                    .fontSize(11)
                    .fontColor(AppColors.textTertiary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Row() {
                  Image($r('app.media.icon_delete'))
                    .width(15)
                    .height(15)
                    .fillColor(AppColors.textTertiary)
                }
                .padding(8)
                .margin({ left: 8 })
                .onClick((): void => {
                  this.removeHistorySession(session.id)
                })
              }
              .width('100%')
              .padding({ left: 12, right: 8, top: 10, bottom: 10 })
              .borderRadius(10)
              .margin({ top: 6 })
              .onClick((): void => {
                this.restoreSession(session.id)
              })
            }, (session: AiSession): string => session.id + '_' + session.updatedAt.toString())

            if (this.historySessions.length > 0) {
              Text('清空全部对话记录')
                .fontSize(12)
                .fontColor(AppColors.destructive)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 14, bottom: 6 })
                .onClick((): void => {
                  this.clearHistoryDialogController.open()
                })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, bottom: 16 })
        }
        .width('100%')
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .backgroundColor(AppColors.bgSecondary)
      .borderRadius({ topLeft: 20, topRight: 20 })
      .padding({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(UIMaterialManager.scrim)
  }

  /**
   * 判断会话是否为当前正在聊的这条。
   *
   * @param session - 会话
   * @returns true 表示当前会话
   */
  private isCurrentSession(session: AiSession): boolean {
    return this.session !== null && this.session.id === session.id
  }

  /**
   * 判断任务是否为当前任务。
   *
   * @param preset - 任务
   * @returns true 表示当前任务
   */
  private isCurrentPreset(preset: AiAgentPreset): boolean {
    return this.preset !== null && this.preset.id === preset.id
  }

  /**
   * 统计当前可用的工具数量。
   *
   * @returns 可用工具数
   */
  private readyToolCount(): number {
    let count: number = 0
    for (let i: number = 0; i < this.toolSummaries.length; i++) {
      if (this.toolSummaries[i].ready) {
        count++
      }
    }
    return count
  }

  /** 当前任务图标。 */
  private presetIcon(): Resource {
    if (this.preset === null) {
      return $r('app.media.icon_ai')
    }
    if (this.preset.icon === 'summary') {
      return $r('app.media.icon_ai_summary')
    }
    if (this.preset.icon === 'profile') {
      return $r('app.media.icon_ai_profile')
    }
    if (this.preset.icon === 'settings') {
      return $r('app.media.icon_ai_settings')
    }
    return $r('app.media.icon_ai')
  }

  // ============================================================
  // 流式气泡（含工具时间线）
  // ============================================================

  /** 渲染正在生成的 AI 气泡。 */
  @Builder
  RenderStreamingBubble() {
    Row() {
      Column() {
        // === 工具调用时间线 ===
        if (this.toolInvocations.length > 0) {
          ForEach(this.toolInvocations, (invocation: AiToolInvocation) => {
            Row() {
              Image(this.toolIcon(invocation))
                .width(13).height(13)
                .fillColor(invocation.status === 'failed' ? AppColors.destructive :
                  (invocation.status === 'running' ? AppColors.primary : AppColors.textTertiary))
              Text(invocation.displayName)
                .fontSize(12)
                .fontColor(AppColors.textSecondary)
                .margin({ left: 6 })
              Text(this.toolSummaryText(invocation))
                .fontSize(12)
                .fontColor(AppColors.textTertiary)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 6 })
                /* 工具调用摘要（检索词 / URL / tid 等）排障与复用价值高；本行无点击，可长按选字复制可见部分。 */
                .copyOption(CopyOptions.LocalDevice)
                .draggable(false)
              if (invocation.status === 'running') {
                LoadingProgress()
                  .width(12).height(12)
                  .color(AppColors.primary)
                  .margin({ left: 4 })
              } else if (invocation.status === 'failed') {
                Text('失败')
                  .fontSize(11)
                  .fontColor(AppColors.destructive)
                  .margin({ left: 4 })
              } else if (invocation.count > 0) {
                Text(invocation.count.toString() + ' 条')
                  .fontSize(11)
                  .fontColor(AppColors.textTertiary)
                  .margin({ left: 4 })
              }
              if (invocation.fromCache) {
                Text('缓存')
                  .fontSize(11)
                  .fontColor(AppColors.textTertiary)
                  .margin({ left: 4 })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .margin({ bottom: 5 })
          }, (invocation: AiToolInvocation): string =>
            invocation.id + '_' + invocation.status + (invocation.fromCache ? '_c' : ''))
        }

        // === 状态提示（无正文且无工具时显示） ===
        if (this.streamingText.length === 0 && this.toolInvocations.length === 0) {
          Row() {
            LoadingProgress()
              .width(20).height(20)
              .color(AppColors.primary)
            Text('  ' + (this.aiStatus.length > 0 ? this.aiStatus : 'AI 思考中...'))
              .fontSize(15)
              .fontColor(AppColors.textSecondary)
          }
        } else if (this.streamingText.length === 0) {
          Row() {
            LoadingProgress()
              .width(14).height(14)
              .color(AppColors.primary)
            Text('  ' + (this.aiStatus.length > 0 ? this.aiStatus : '正在生成回答...'))
              .fontSize(13)
              .fontColor(AppColors.textSecondary)
          }
          .margin({ top: 2 })
        }

        // === 流式正文 ===
        if (this.streamingText.length > 0) {
          MdStreamingContentView({
            text: this.streamingText,
            onLinkClick: (href: string): void => { this.openExternalLink(href) }
          })
            .margin({ top: this.toolInvocations.length > 0 ? 6 : 0 })
        }
      }
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor(AppColors.bgSecondary)
      .borderRadius({ topLeft: 4, topRight: 14, bottomLeft: 14, bottomRight: 14 })
      .width('100%')
      .constraintSize({ maxWidth: '85%' })
    }
    .width('100%')
    .justifyContent(FlexAlign.Start)
    .margin({ top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Top)
  }

  // ============================================================
  // 已完成气泡
  // ============================================================

  /** 渲染单条已完成的聊天气泡。 */
  @Builder
  RenderBubble(bubble: ChatBubble) {
    Row() {
      if (bubble.role === 'user') {
        // 用户气泡：紧凑包裹文字，右对齐
        Column() {
          Text(bubble.content)
            .fontSize(15)
            .fontColor(AppColors.white)
            .lineHeight(24)
            /* 用户提问同属对话正文：IM 惯例长按可选择片段复制（AI 回答侧见 `MdNodesView`）。 */
            .copyOption(CopyOptions.LocalDevice)
            .draggable(false)
        }
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .backgroundColor(AppColors.primary)
        .borderRadius({ topLeft: 14, topRight: 4, bottomLeft: 14, bottomRight: 14 })
        .constraintSize({ maxWidth: '80%' })
      } else {
        // AI 气泡：撑满宽度（给 MdContentView 确定宽度上下文），左对齐
        Column() {
          // 工具调用时间线（完整轮次）
          if (bubble.toolInvocations.length > 0) {
            ForEach(bubble.toolInvocations, (invocation: AiToolInvocation) => {
              Row() {
                Image(this.toolIcon(invocation))
                  .width(12).height(12)
                  .fillColor(invocation.status === 'failed' ? AppColors.destructive : AppColors.textTertiary)
                Text(invocation.displayName)
                  .fontSize(12)
                  .fontColor(AppColors.textTertiary)
                  .margin({ left: 6 })
                Text(this.toolSummaryText(invocation))
                  .fontSize(12)
                  .fontColor(AppColors.textTertiary)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ left: 6 })
                  /* 同流式工具行：可长按选字复制可见部分。 */
                  .copyOption(CopyOptions.LocalDevice)
                  .draggable(false)
                if (invocation.status === 'failed') {
                  Text('失败')
                    .fontSize(11)
                    .fontColor(AppColors.destructive)
                } else if (invocation.count > 0) {
                  Text(invocation.count.toString() + ' 条')
                    .fontSize(11)
                    .fontColor(AppColors.textTertiary)
                }
                if (invocation.fromCache) {
                  Text('缓存')
                    .fontSize(11)
                    .fontColor(AppColors.textTertiary)
                    .margin({ left: 6 })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .margin({ bottom: 5 })
            }, (invocation: AiToolInvocation): string =>
              invocation.id + '_' + invocation.status + (invocation.fromCache ? '_c' : ''))
          }

          /* 恢复出来的会话没有实时时间线对象，用持久化的证据摘要说明"这轮依据什么" */
          if (bubble.toolInvocations.length === 0 && bubble.evidence.length > 0) {
            Column() {
              ForEach(bubble.evidence, (line: string, index: number) => {
                Row() {
                  Image($r('app.media.icon_ai_analyzing'))
                    .width(11).height(11)
                    .fillColor(AppColors.textTertiary)
                  Text(line)
                    .fontSize(11)
                    .fontColor(AppColors.textTertiary)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ left: 5 })
                    /* 恢复会话时的「读过的资料」证据行：定位 AI 依据，可长按选字复制可见部分。 */
                    .copyOption(CopyOptions.LocalDevice)
                    .draggable(false)
                }
                .width('100%')
                .margin({ bottom: 4 })
              }, (line: string, index: number): string => index.toString() + '|' + line.length.toString())
            }
            .width('100%')
            .margin({ bottom: 4 })
          }

          MdContentView({
            text: bubble.content,
            onLinkClick: (href: string): void => { this.openExternalLink(href) }
          })

          /* 客户端提示只渲染、不写回 content；因此不会污染下一轮历史 */
          if (bubble.notice.length > 0) {
            Text(bubble.notice)
              .fontSize(12)
              .fontColor(AppColors.textTertiary)
              .lineHeight(18)
              .width('100%')
              .margin({ top: 8 })
              /* 客户端提示（截断/轮数/预算/重试原因）不在整条「复制」按钮的复制范围内，
                 且解释回答为何不完整：本行无点击，可长按选字复制。 */
              .copyOption(CopyOptions.LocalDevice)
              .draggable(false)
          }

          // 可点击结果卡片：把 AI 的输出落回原生页面
          if (bubble.cards.length > 0) {
            Column() {
              ForEach(bubble.cards.slice(0, MAX_VISIBLE_CARDS), (card: AiToolCard, index: number) => {
                Row() {
                  Image(this.cardIcon(card))
                    .width(14)
                    .height(14)
                    .fillColor(AppColors.primary)
                  Column() {
                    Text(card.title)
                      .fontSize(13)
                      .fontColor(AppColors.textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (card.subtitle.length > 0) {
                      Text(card.subtitle)
                        .fontSize(11)
                        .fontColor(AppColors.textTertiary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ top: 1 })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .margin({ left: 8 })
                  Text('打开 ›')
                    .fontSize(11)
                    .fontColor(AppColors.primary)
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .margin({ top: index === 0 ? 0 : 4 })
                .backgroundColor(AppColors.bgTertiary)
                .borderRadius(8)
                .onClick((): void => {
                  this.openCard(card)
                })
              }, (card: AiToolCard): string => card.kind + '|' + card.title + '|' + card.params)
            }
            .width('100%')
            .margin({ top: 8 })
          }

          // 引用来源
          if (bubble.sources.length > 0) {
            Column() {
              Text('参考来源')
                .fontSize(11)
                .fontColor(AppColors.textTertiary)
                .width('100%')
                .margin({ bottom: 3 })

              ForEach(bubble.sources.slice(0, MAX_VISIBLE_SOURCES), (source: AiToolSource, index: number) => {
                Text((index + 1).toString() + '. ' + (source.title.length > 0 ? source.title : source.url))
                  .fontSize(11)
                  .fontColor(AppColors.primary)
                  .width('100%')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ bottom: 3 })
                  .onClick((): void => {
                    this.openExternalLink(source.url)
                  })
              }, (source: AiToolSource): string => source.url)
            }
            .width('100%')
            .margin({ top: 8 })
            .padding({ top: 6 })
            .border({
              width: { top: 0.5 },
              color: { top: AppColors.separator },
              style: { top: BorderStyle.Solid }
            })
          }

          // 气泡操作行
          Row() {
            if (bubble.stopped) {
              Text('已停止')
                .fontSize(11)
                .fontColor(AppColors.textTertiary)
            }
            Blank()
            if (this.canRetry(bubble) && bubble.content.length > 0) {
              Text('↻ 重新生成')
                .fontSize(11)
                .fontColor(AppColors.textTertiary)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .onClick((): void => {
                  this.regenerate()
                })
            }
            Text('复制')
              .fontSize(11)
              .fontColor(AppColors.textTertiary)
              .padding({ left: 8, right: 4, top: 4, bottom: 4 })
              .onClick((): void => {
                this.copyText(bubble.content)
              })
          }
          .width('100%')
          .margin({ top: 6 })
          .alignItems(VerticalAlign.Center)
        }
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .backgroundColor(AppColors.bgSecondary)
        .borderRadius({ topLeft: 4, topRight: 14, bottomLeft: 14, bottomRight: 14 })
        .width('100%')
        .constraintSize({ maxWidth: '85%' })
      }
    }
    .width('100%')
    .justifyContent(bubble.role === 'user' ? FlexAlign.End : FlexAlign.Start)
    .margin({ top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Top)
  }

  // ============================================================
  // 工具展示辅助
  // ============================================================

  /**
   * 工具调用图标。
   *
   * @param invocation - 工具调用记录
   * @returns 图标资源
   */
  private toolIcon(invocation: AiToolInvocation): Resource {
    if (invocation.name === 'web_fetch') {
      return $r('app.media.icon_link')
    }
    if (invocation.name === 'web_search') {
      return $r('app.media.icon_search')
    }
    if (invocation.name === 'nga_read_thread') {
      return $r('app.media.icon_chat_bubble')
    }
    if (invocation.name === 'nga_list_topics' || invocation.name === 'nga_search_topics') {
      return $r('app.media.icon_category')
    }
    if (invocation.name === 'nga_get_user' || invocation.name === 'nga_search_user' ||
      invocation.name === 'nga_user_activity') {
      return $r('app.media.icon_person')
    }
    if (invocation.name === 'nga_list_forums' || invocation.name === 'nga_search_forum') {
      return $r('app.media.icon_globe')
    }
    if (invocation.name === 'nga_list_favorites') {
      return $r('app.media.icon_star')
    }
    // 「我的」本地资料与社交推送：图标与个人主页对应入口保持一致
    if (invocation.name === 'nga_my_history') {
      return $r('app.media.profile_history')
    }
    if (invocation.name === 'nga_my_saved') {
      return $r('app.media.icon_export')
    }
    if (invocation.name === 'nga_my_tracked' || invocation.name === 'nga_my_notifications') {
      return $r('app.media.icon_bell')
    }
    if (invocation.name === 'nga_my_messages') {
      return $r('app.media.icon_mail')
    }
    if (invocation.name === 'nga_my_following') {
      return $r('app.media.icon_people')
    }
    if (invocation.name === 'nga_my_posts') {
      return $r('app.media.profile_topics')
    }
    if (invocation.name === 'nga_my_replies') {
      return $r('app.media.profile_replies')
    }
    return $r('app.media.icon_ai_analyzing')
  }

  /**
   * 卡片图标。
   *
   * @param card - 卡片
   * @returns 图标资源
   */
  private cardIcon(card: AiToolCard): Resource {
    if (card.kind === 'user') {
      return $r('app.media.icon_person')
    }
    if (card.kind === 'forum') {
      return $r('app.media.icon_category')
    }
    // 通知卡片：route 仍是 thread（点击打开对应帖子），只是图标用铃铛以区分来源
    if (card.kind === 'notification') {
      return $r('app.media.icon_bell')
    }
    // 私信会话卡片：点击打开该会话详情
    if (card.kind === 'message') {
      return $r('app.media.icon_mail')
    }
    return $r('app.media.icon_chat_bubble')
  }

  /**
   * 工具调用摘要文案（参数可能是 JSON，截断展示）。
   *
   * @param invocation - 工具调用记录
   * @returns 摘要
   */
  private toolSummaryText(invocation: AiToolInvocation): string {
    let summary: string = invocation.summary.trim()
    if (summary.startsWith('{')) {
      summary = this.extractArgumentPreview(summary)
    }
    if (summary.length > 60) {
      return summary.substring(0, 60) + '…'
    }
    return summary
  }

  /**
   * 从 JSON 参数里提取 query / url / key / tid / uid 作为展示文案。
   *
   * @param argumentsText - 参数 JSON
   * @returns 展示文案
   */
  private extractArgumentPreview(argumentsText: string): string {
    try {
      const parsed: Record<string, Object> = JSON.parse(argumentsText) as Record<string, Object>
      const candidateKeys: string[] = ['query', 'url', 'key', 'tid', 'uid', 'username', 'fid', 'folder_id']
      for (let i: number = 0; i < candidateKeys.length; i++) {
        const value: Object | undefined = parsed[candidateKeys[i]]
        if (typeof value === 'string') {
          return value as string
        }
      }
    } catch (e) {
      return argumentsText
    }
    return argumentsText
  }

  // ============================================================
  // 底部输入栏
  // ============================================================

  /** 渲染底部输入栏。 */
  @Builder
  RenderInputBar() {
    Column() {
      /*
       * 记忆用量条：让「上下文还剩多少、有没有被压缩」对用户可见。
       * 只在有数据后出现（memoryText 为空表示尚未产生一次请求）。
       */
      if (this.memoryText.length > 0) {
        Column() {
          Row() {
            Row()
              .width(Math.round(this.memoryRatio * 100).toString() + '%')
              .height(3)
              .borderRadius(2)
              .backgroundColor(this.memoryRatio >= 0.8 ? AppColors.warning : AppColors.primary)
          }
          .width('100%')
          .height(3)
          .borderRadius(2)
          .backgroundColor(AppColors.separator)

          Text(this.memoryText)
            .fontSize(11)
            .fontColor(AppColors.textSecondary)
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 6 })
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .padding({ left: 16, right: 16, bottom: 8 })
      }

      Row() {
        TextInput({ text: this.inputText, placeholder: this.isSending ? '正在生成，可点停止…' : '输入问题或追问…' })
          .layoutWeight(1)
          .fontSize(15)
          .fontColor(UIMaterialManager.inputForeground)
          .placeholderColor(UIMaterialManager.adaptiveSecondaryForeground)
          .caretColor(UIMaterialManager.inputForeground)
          .height(44)
          .padding({ left: 16, right: 16 })
          .borderRadius(22)
          .attributeModifier(UIMaterialManager.inputMaterial)
          .keyboardAppearance(resolveKeyboardAppearance(this.effectiveColorMode))
          .enterKeyType(EnterKeyType.Send)
          .enabled(!this.isSending)
          .onChange((value: string): void => {
            this.inputText = value
          })
          .onSubmit((): void => {
            this.sendMessage(this.inputText)
          })

        if (this.isSending) {
          Button('停止')
            .type(ButtonType.Capsule)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.white)
            .backgroundColor(AppColors.destructive)
            .height(44)
            .constraintSize({ minWidth: 76 })
            .padding({ left: 16, right: 16 })
            .margin({ left: 8 })
            .onClick((): void => {
              this.stopGenerating()
            })
        } else {
          Button('发送')
            .type(ButtonType.Capsule)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.white)
            .backgroundColor(AppColors.primary)
            .height(44)
            .constraintSize({ minWidth: 76 })
            .padding({ left: 16, right: 16 })
            .margin({ left: 8 })
            .enabled(this.inputText.trim().length > 0)
            .onClick((): void => {
              this.sendMessage(this.inputText)
            })
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 720 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(Color.Transparent)
    .alignItems(HorizontalAlign.Center)
  }
}
