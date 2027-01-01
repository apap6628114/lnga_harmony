import { curves } from '@kit.ArkUI'
import { alignReadingAnchor, isHorizontalSwipeDrag, ReadingGesture, PullHint } from '../common/components/ReadingGesture'
import { LengthMetrics, CustomContentDialog } from '@kit.ArkUI'
import { common, Context } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'

import { appStore } from '../store/AppStore'
import { clampThreadPagingPage, hasThreadPagingModeChanged } from '../store/settings/domain/ReadingSettings'
import { QuoteDialogStack, QuotedFloorDialog, QuoteDialogPostSync, readQuotedFloor,
  isInPageProfileLink } from '../common/dialogs/QuotedFloorDialog'
import {
  AiAgentPreset,
  PRESET_ENTRY_THREAD
} from '../model/AiAgentPreset'
import { routerStore, Screen, ThreadSource } from '../store/RouterStore'
import { getThread, THREAD_FLOOR_MISSING_ERROR, ONLY_AUTHOR_OPT,
  ANONYMOUS_TOPIC_AUTHOR_ID } from '../service/api/ThreadApi'
import { votePost } from '../service/api/FavoriteApi'
import { ThreadResult } from '../model/ThreadResult'
import {
  EditSnapshot,
  FetchPageResult,
  PageNavigationSource,
  ThreadLoadMode,
  ThreadPageFetch
} from '../model/ThreadPageLoad'
import type { PostReplyResult } from '../model/ThreadResult'
import type { PostInfo } from '../model/PostInfo'
import type { SavedThread } from '../model/SavedThread'
import { VoteResult } from '../model/NgaApiResults'
import { FavoriteMembershipState } from '../model/Favorite'
import { getCachedBBNodes } from '../parser/bbcode/BBCodeCache'
import { preWarmPosts } from '../common/utils/PostWarmup'
import {
  AppColors,
  HDS_BAR_CONTENT_OFFSET_Y,
  HDS_BAR_PADDING,
  HDS_BAR_SIZE,
  NAV_BAR_H,
  ThreadNavMode
} from '../common/constants/Constants'
import { PanelNavBar, NavBarMenuItem } from '../common/components/PanelNavBar'
import { HdsMaterialHost } from '../common/components/HdsMaterialHost'
import { PostItem } from '../common/components/PostItem'
import { PostInfoDataSource } from '../common/datasource/LazyDataSource'
import { LoadingStateView, ErrorStateView } from '../common/components/PageStateView'
import { dismissAnalyzerSessions } from '../common/media/ImageAnalyzerSession'
import {
  dismissContentSelections,
  dismissTextSelectionForScrollSource,
} from '../common/components/bbcode/BBCodeSelectionSession'
import { floatingLayerStore, FloatingPage } from '../store/FloatingLayerStore'
import { replyManager, ReplyType } from '../common/managers/ReplyManager'
import { withTimeout } from '../common/utils/TimeoutUtils'
import { resolveKeyboardAppearance } from '../common/utils/KeyboardAppearanceUtils'
import { ANONYMOUS_NAME_PREFIX } from '../parser/AnonymousParser'
import { bbNodesToPlainText } from '../common/utils/Utils'
import { resolveFloorSubject } from '../common/utils/ThreadTreeBuilder'
import { unescapeHtml } from '../parser/_shared/HtmlEntityCodec'
import { TtsPlayer } from '../common/media/TtsPlayer'
import { shareThread, sharePost } from '../common/utils/ShareUtils'
import { SaveThreadContent } from '../common/dialogs/SaveThreadDialogs'
import { AiTaskPickerContent } from '../common/dialogs/AiTaskPickerContent'
import { ThreadTrackContent } from '../common/dialogs/ThreadTrackDialogs'
import { getSavedThreadResult } from '../service/SavedThreadService'
import { TrackedThread, TRACK_DEFAULT_KEEP_DAYS } from '../model/TrackedThread'
import { openImageViewer as sharedOpenImageViewer, handleForumLink, parseInAppThreadLink,
  InAppThreadLink, openProfileCardAt } from '../common/utils/LinkUtils'
import {
  buildReadAloudMetadata,
  canResumeReadingProgress,
  favoriteMenuLabel,
  findTopicAuthorName,
  isAuthorKeyUsable,
  isSavedThreadSource,
  isTopicAuthorPost,
  visibleThreadSubject
} from '../common/utils/ThreadPostUtils'
import { buildThreadMenuItems, ThreadMenuHost } from '../common/components/thread-menu/ThreadMenuItems'
import { saveThreadWithToast, submitThreadTrack } from '../common/utils/ThreadPageActions'
import {
  applyReplaceEditGuard,
  EditContentGuard,
  EditGuardOutcome,
  EditGuardState,
  MergePageResult,
  ReplaceEditGuardResult,
  resolveRefreshPlan,
  ThreadPaginationManager,
  ThreadRefreshPlan,
  ThreadRefreshTrigger
} from '../common/managers/ThreadPaginationManager'
import type { ThreadInfo } from '../model/Thread'
import { Logger, DOMAIN_UI, formatError } from '../common/utils/Logger'
import { getActiveAiValidationMessage } from '../service/ai/ActiveAiService'
import { applyBlacklistStateToPosts } from '../common/utils/BlacklistUtils'
import { injectQuoteContent } from '../common/utils/QuoteInjection'
import { HoldingHandMonitor, HoldingHandStatus } from '../common/managers/HoldingHandMonitor'
import { UIMaterialManager } from '../common/managers/UIMaterialManager'
import { TitleScrollEffect } from '../common/utils/TitleScrollEffect'
import { bumpAppStorageVersion } from '../common/utils/AppStorageVersion'
import {
  clearAllVoteSnapshots,
  POLL_VOTE_VERSION_KEY,
  PollVoteSnapshot,
  publishVoteSnapshot,
  reconcilePollSnapshot,
  reconcileVoteSnapshot,
  readVoteSnapshot,
  THREAD_VOTE_VERSION_KEY,
  VoteSnapshot
} from '../common/utils/VoteSync'
import { ThreadTreeGuidePolicy } from '../common/utils/ThreadTreeGuidePolicy'
import { resolveArchiveStartPage } from '../common/utils/SavedThreadPageUtils'
import {
  PAGE_PICKER_ELLIPSIS,
  PAGE_PICKER_MAX_DIRECT,
  buildPageArray,
  parsePageInput
} from '../common/utils/PagePicker'
import { ReadingProgressEntry } from '../store/ReadingProgressStore'

const logger = new Logger(DOMAIN_UI, 'ThreadPanel')

/**
 * 页面内沿用 `PAGE_BAR_*` 旧名（历史注释与排障记录都按这个名字引用），
 * 取值统一指向 `Constants` 的 HDS 悬浮栏几何——改尺寸只改那一处。
 */
/** 右下角页码指示器的材质块高度（vp）：与回复按钮共用 HDS 悬浮栏尺寸。 */
const PAGE_BAR_H = HDS_BAR_SIZE

/**
 * 页码指示器材质块的**两端内边距**（vp）：页码内容铺满整块材质，首尾元素靠它离边。
 * 内容必须铺满材质块（用显式宽度，不用 `'100%'`），否则内容会跟着 HDS 页签项的对齐方式
 * 整体偏移——实测现象是"1 左边空一大块、『到』右侧贴死边界"。
 */
const PAGE_BAR_PAD = HDS_BAR_PADDING

/** 页码指示器里「到」格的宽度（vp）：显式给定，宽度分档才不依赖文字度量。 */
const PAGE_BAR_GOTO_W = 22

/**
 * 页码指示器里"当前页定位点"（数字下的「•」）相对**居中位置**的下移量（vp）。
 *
 * 这里必须用 `offset` 而不是 `position`：`position` 是相对父容器左上角的**绝对坐标**，
 * 数字格一旦从固定高度改成铺满内容区，绝对坐标就把点顶到材质块下边界上（真机现象：
 * "文字居中靠下、定位点压在组件边界上"）。`offset` 相对的是元素自身的居中落点，
 * 容器怎么变都跟着数字走。
 *
 * 取值下限：数字（fontSize 14）字形底边约在内容中心 **+7.5vp**，点（fontSize 10）字形顶边在
 * `offset - 2`，所以 `offset` 小于 **9.5** 时点会**压到数字上**（真机现象：文字与定位点重叠）。
 * 取 10 让两者正好贴住、留出约 0.5vp 的缝；材质块下半还余约 3.5vp，不会碰到边界。
 */
const PAGE_BAR_DOT_OFFSET = 11

/**
 * 页码条内容的整体垂直补偿（vp，负值上移）。
 *
 * **来由（真机截图逐像素实测，不是拍脑袋）**：材质块 y 范围 1579~1683（中心 1631），而页码
 * 数字的墨迹范围是 1618~1657（中心 1637.5）——内容在材质块里**天生偏低约 2.5vp**，同一个面板里
 * 回复按钮的图标却是严格居中的（1605~1657，中心 1631）。也就是说 HDS 悬浮栏的内容区并不是与
 * 材质块同心。这里补回这个差值，让数字、"到"与分隔线的视觉中心落回材质块中心。
 *
 * 换设备/系统版本后若又出现"整体偏下/偏上"，只调这一个值。
 */
const PAGE_BAR_CONTENT_OFFSET_Y = HDS_BAR_CONTENT_OFFSET_Y

const PAGE_LOAD_AHEAD_ITEMS: number = 3
// 上拉达到刷新距离的四分之一才切换尾部提示，真正刷新仍需拉满并松手。
const FOOTER_PULL_INTENT: number = 0.25

/** 每页独立持有列表与滚动控制器。滑到中间只切换交互归属，不替换节点。 */
class ThreadPane {
  source: PostInfoDataSource = new PostInfoDataSource()
  scroller: Scroller = new Scroller()
  start: number = 0
  center: number = 0
  end: number = 0
  space: number = 0
  blur: number = 0
  mounted: boolean = false
  /** 首次挂载时是否有历史锚点待恢复（无论是否活动页都要恢复）。 */
  pendingRestore: boolean = false
  /** 是否已为挂载恢复安排下一帧任务，避免重复排程。 */
  restoreScheduled: boolean = false
  /** 是否已发出恢复滚动命令（此前到达的默认 onScrollIndex 不得覆盖锚点）。 */
  restoreScrollIssued: boolean = false
  /** 恢复滚动命令发出后是否已收到真实 onScrollIndex 更新。 */
  restoreScrollObserved: boolean = false
  /* 滑页 pane 离开时保存的楼层-页码映射，用于切回驻留页时恢复窗口对应关系
     （滑页一页一 List，正常只含当前页）。 */
  pages: number[] = []
  id: number
  page: number
  result: ThreadResult

  constructor(id: number, page: number, result: ThreadResult) {
    this.id = id
    this.page = page
    this.result = result
    this.source.replaceAll(result.posts)
  }
}

interface FloorPosition {
  pid: number
  offset: number
  /** 离开该页时的自动恢复短尾补白（`contentEndOffset`），恢复时一并带回。 */
  space: number
}

/**
 * 帖子详情面板。
 *
 * 修改滚动、分页或标题栏布局前必须先阅读 `docs/THREAD_DESIGN.md`。
 * 固定透明标题栏覆盖全屏列表，顶部安全区只由 `contentStartOffset` 表达；
 * 禁止重新引入伪列表占位项或全局索引补偿。
 */
@Component
export struct ThreadPanel {
  private drag: ReadingGesture = new ReadingGesture()
  @State private barHidden: boolean = false
  @State private pullProgress: number = 0
  @State private busyEdge: number = 0
  /** 刷新请求代际：REPLACE / 切帖 / 离页递增，旧刷新在 finally 中据此放弃清理。 */
  private refreshToken: number = 0
  /** 滑页锚点恢复代际：REPLACE / 切帖 / 离页 / 清 pane 递增，旧恢复定时器不得再改页面状态。 */
  private paneRestoreToken: number = 0
  /** 投票记录加载代际：切帖 / 离页递增，旧帖异步结果不得覆盖新帖已投集合。 */
  private voteLoadToken: number = 0
  /** 最近一次生效的楼层导航模式（设置版本回调只在真正变化时归一化窗口）。 */
  private appliedThreadNavMode: string = ''
  /** 最近一次生效的滑页翻页状态（`canSwipePage()` 的生效值，非原始开关）。 */
  private appliedSwipePaging: boolean = false
  /** 是否已记录首次生效的翻页模式：避免初始挂载/同步阶段误触发归一化。 */
  private pagingModeReady: boolean = false
  /** 页面是否已销毁：销毁后迟到的设置回调不得再触发加载或改写状态。 */
  private pagingDisposed: boolean = false

  private handleListTouch(event: TouchEvent): void {
    const down = event.type === TouchType.Down
    if (down) this.resumeTicket++
    const eligible = down && !this.settling && !this.isLoading && !this.busyEdge && !this.isSavedSource() && !this.singlePostFallback &&
      !this.refreshingReplies && !this.listNavigationPending && !this.prependAnchorPending && !this.isActivePaneRestoring()
    const top = eligible && this.scroller.currentOffset().yOffset <=
      1 - TitleScrollEffect.getContentStartOffset(this.statusBarHeight)
    const bottom = eligible && this.scroller.isAtEnd() && this.mgr.loadedPageEnd === this.mgr.totalPages
    const action = this.drag.touch(event, this.mgr.getGeneration(), top, bottom,
      (hidden: boolean): void => {
        if (this.barHidden !== hidden) this.barHidden = hidden
      })
    if (this.drag.pull !== 0) {
      this.pullProgress = this.drag.pull
    } else if (this.pullProgress !== 0) {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, (): void => {
        this.pullProgress = 0
      })
    }
    if (action && !this.busyEdge) {
      const trigger: number = action > 0 ? ThreadRefreshTrigger.TOP : ThreadRefreshTrigger.BOTTOM
      this.startRefresh(trigger, action)
    }
  }

  /**
   * 当前是否处于无缝连续窗口模式（非传统翻页/滑页）。
   *
   * 只有无缝模式允许把服务端新增的后续页追加进当前连续窗口；传统翻页与滑页
   * 一页一 List，新增页必须由独立 pane 的 warm/prepare 承担。
   *
   * @returns 是否为无缝连续窗口模式
   */
  private isContinuousWindowMode(): boolean {
    return appStore.settings.threadNavMode !== ThreadNavMode.PAGE
  }

  /**
   * 当前活动 pane 是否仍在等待恢复锚点。
   *
   * @returns 恢复事务进行中时为 true
   */
  private isActivePaneRestoring(): boolean {
    return this.panes.some((pane: ThreadPane): boolean => pane.id === this.activeId && pane.pendingRestore)
  }

  /**
   * 作废在途刷新并立即释放刷新态。
   *
   * 用于新的加载会话（REPLACE / 切帖 / 离页）开始：旧刷新请求即使稍后返回，其 finally
   * 也因 token 不匹配而不能清掉新会话的 `refreshingReplies` / `busyEdge`。
   *
   * 注意：这里不清理 `lastEditSnapshot`。REPLACE 可能是窗口外编辑后的跨页跳转，
   * 编辑快照必须保留到目标页；清理时机见 `onThreadChanged`、`aboutToDisappear`、
   * `handleEditSend`（新编辑覆盖）与编辑保护确认/归一化后的收尾。
   */
  private invalidateRefresh(): void {
    this.refreshToken++
    this.refreshingReplies = false
    this.busyEdge = 0
  }

  /**
   * 帖子数量或窗口内容变化后清除自动恢复短尾补白，避免残留空白。
   */
  private clearResumeSpaceOnContentChange(): void {
    if (this.resumeSpace !== 0) this.resumeSpace = 0
    const active: ThreadPane | undefined = this.panes.find((pane: ThreadPane): boolean => pane.id === this.activeId)
    if (active !== undefined && active.space !== 0) active.space = 0
  }

  /**
   * 将管理器当前窗口同步回活动 pane 的帖子/页码映射（刷新与静默合并后保持两者一致）。
   */
  private syncActivePaneWindow(): void {
    const active: ThreadPane | undefined = this.panes.find((pane: ThreadPane): boolean => pane.id === this.activeId)
    if (active !== undefined) {
      active.result.posts = this.mgr.posts
      active.pages = this.mgr.pageOfIndex
    }
  }

  /**
   * 把当前待保护的编辑快照转为 mergePage / REPLACE 整页替换共用的三态编辑保护。
   *
   * 主动刷新、回复后静默刷新（包括非 EDIT 合并）与 loadPosts(REPLACE)（窗口外编辑
   * 跨页跳转）都必须携带同一保护：只要服务端尚未确认这次编辑，任何合并/替换到被
   * 编辑楼层的路径都不得用旧缓存正文覆盖乐观正文。
   *
   * @returns 编辑保护；没有待确认编辑时返回 undefined
   */
  private currentEditGuard(): EditContentGuard | undefined {
    const snapshot: EditSnapshot | null = this.lastEditSnapshot
    if (snapshot === null) {
      return undefined
    }
    const guard: EditContentGuard = new EditContentGuard()
    guard.pid = snapshot.pid
    guard.oldContent = snapshot.oldContent
    guard.newContent = snapshot.newContent
    return guard
  }

  /**
   * 三态编辑保护的收尾：确认或接受归一化正文后，按实际生效楼层同步仍打开的
   * 引用弹窗，并清理编辑快照（服务端已接受本次编辑）。旧缓存（STALE）不在此列：
   * 调用方保留快照等待下一次确认/归一化。
   *
   * @param outcome - 三态判定结果
   * @param effective - 实际生效楼层；缺失时仅清理快照、不同步弹窗
   */
  private finishEditGuard(outcome: EditGuardOutcome, effective: PostInfo | null): void {
    if (outcome.state === EditGuardState.STALE) {
      return
    }
    if (effective !== null) {
      this.quoteDialogStack.syncPost(effective)
    }
    const snapshot: EditSnapshot | null = this.lastEditSnapshot
    if (snapshot !== null && snapshot.pid === outcome.pid) {
      this.lastEditSnapshot = null
    }
  }

  /**
   * 处理合并结果的编辑保护判定。
   *
   * - 旧缓存（STALE）：mergePage 已保留乐观正文，这里不误把旧正文同步给引用弹窗，
   *   并保留快照等待下一次刷新确认；
   * - 归一化（NORMALIZED）或确认（CONFIRMED）：按实际生效正文同步仍打开的引用弹窗，
   *   并清理编辑快照（服务端已接受本次编辑）。
   *
   * @param result - mergePage 结果
   */
  private applyEditMergeOutcome(result: MergePageResult): void {
    const outcome: EditGuardOutcome | null = result.editOutcome
    if (outcome === null || outcome.state === EditGuardState.STALE) {
      return
    }
    const editedIndex: number = this.mgr.findPostIndex(outcome.pid)
    let effective: PostInfo | null = null
    if (editedIndex >= 0) {
      effective = this.mgr.posts[editedIndex]
    }
    this.finishEditGuard(outcome, effective)
  }

  /**
   * 处理 REPLACE 整页替换路径的编辑保护判定（窗口外编辑跨页跳转）。
   *
   * - 页面不含被编辑楼层（outcome 为 null）：不清理快照，继续跨页等待目标页；
   * - 旧缓存（STALE）：applyReplaceEditGuard 已让页面显示乐观正文，不同步旧正文给
   *   引用弹窗，并保留快照等待后续确认/归一化；
   * - 归一化（NORMALIZED）或确认（CONFIRMED）：接受服务端实际生效楼层，同步仍打开的
   *   引用弹窗并清理快照。
   *
   * @param result - applyReplaceEditGuard 结果
   */
  private applyEditReplaceOutcome(result: ReplaceEditGuardResult): void {
    const outcome: EditGuardOutcome | null = result.outcome
    if (outcome === null) {
      return
    }
    this.finishEditGuard(outcome, result.effectivePost)
  }

  /**
   * 收集一次合并实际替换/追加到窗口的帖子，供投票快照对账使用。
   *
   * 编辑保护跳过旧缓存时不产生 updatedIndices，自然不会被对账；归一化/确认后的
   * 楼层在窗口内是服务端最新对象。
   *
   * @param result - mergePage 结果
   * @param target - 收集目标数组
   */
  private collectMergedPosts(result: MergePageResult, target: PostInfo[]): void {
    for (let i: number = 0; i < result.updatedIndices.length; i++) {
      const index: number = result.updatedIndices[i]
      if (index >= 0 && index < this.mgr.posts.length) {
        target.push(this.mgr.posts[index])
      }
    }
    for (let i: number = 0; i < result.appendedPosts.length; i++) {
      target.push(result.appendedPosts[i])
    }
  }

  /**
   * 刷新/静默合并成功后对账已存在的投票快照。
   *
   * 组件初始化与版本更新优先读快照；若刷新后不更新快照，旧快照里的乐观分数会盖住
   * 服务端最新分数。这里只对已有快照的 pid 写入服务端 `score/score_2` 与页面当前
   * `votedUpPids/votedDownPids`，并推进版本号让所有已挂载实例重新应用；主楼投票帖
   * 快照存在且 `post.vote` 可解析时更新投票数据并保留已投状态。没有快照的 pid 不创建。
   *
   * @param posts - 本次合并实际生效的楼层
   */
  private reconcileVoteSnapshots(posts: PostInfo[]): void {
    if (posts.length === 0) {
      return
    }
    const uid: string = appStore.auth.uid
    let voteUpdated: boolean = false
    let pollUpdated: boolean = false
    for (let i: number = 0; i < posts.length; i++) {
      const post: PostInfo = posts[i]
      const pidKey: string = String(post.pid)
      const snapshot: VoteSnapshot | undefined = reconcileVoteSnapshot(uid, post.pid,
        post.score, post.score_2, this.votedUpPids.has(pidKey), this.votedDownPids.has(pidKey))
      if (snapshot !== undefined) {
        voteUpdated = true
      }
      if (post.lou === 0) {
        const poll: PollVoteSnapshot | undefined = reconcilePollSnapshot(uid, post.tid, post.vote)
        if (poll !== undefined) {
          pollUpdated = true
        }
      }
    }
    if (voteUpdated) {
      bumpAppStorageVersion(THREAD_VOTE_VERSION_KEY)
    }
    if (pollUpdated) {
      bumpAppStorageVersion(POLL_VOTE_VERSION_KEY)
    }
  }

  /**
   * 当前不能开始刷新的原因；空串表示可以刷新。
   *
   * @returns 阻断原因
   */
  private refreshBlockedReason(): string {
    if (this.isSavedSource()) return '离线存档不支持刷新'
    if (this.refreshingReplies) return '正在刷新，请稍候'
    if (this.hasError) return '帖子加载失败，请先重试'
    if (this.isLoading) return '帖子正在加载，请稍候'
    if (this.singlePostFallback) return '当前为单帖视图，暂不支持刷新'
    if (this.listNavigationPending || this.prependAnchorPending) return '正在定位楼层，请稍候'
    if (!this.listMounted) return '列表尚未就绪，请稍候'
    if (this.settling || this.slideX !== 0) return '正在翻页，请稍候'
    if (this.isActivePaneRestoring()) return '正在恢复阅读位置，请稍候'
    return ''
  }

  /**
   * 刷新按钮是否可用（用于视觉弱化；点击时仍会给出具体原因提示）。
   *
   * @returns 可刷新时为 true
   */
  private canRefreshNow(): boolean {
    return this.refreshBlockedReason().length === 0
  }

  /**
   * 启动一次刷新：解析刷新范围、分配刷新 token 并接管边缘提示。
   *
   * @param trigger - 触发来源（顶部下拉 / 底部下拉 / 刷新按钮）
   * @param edge - 手势边缘（正数顶部、负数底部；按钮为 0）
   */
  private startRefresh(trigger: number, edge: number): void {
    const blocked: string = this.refreshBlockedReason()
    if (blocked.length > 0) {
      if (edge === 0) appStore.showToast(blocked)
      return
    }
    const plan: ThreadRefreshPlan = resolveRefreshPlan(trigger, this.mgr.loadedPageStart,
      this.mgr.loadedPageEnd, this.displayPage, this.mgr.totalPages, this.isContinuousWindowMode())
    if (plan.page <= 0) {
      if (edge === 0) appStore.showToast('当前没有可刷新的页面')
      return
    }
    const token: number = ++this.refreshToken
    this.busyEdge = edge
    this.refreshReplies(plan, token).finally((): void => {
      if (token === this.refreshToken) {
        this.busyEdge = 0
      }
    })
  }

  /**
   * 底部刷新按钮入口：末页走末页刷新，非末页原地刷新当前可见页。
   */
  private handleRefreshButton(): void {
    this.startRefresh(ThreadRefreshTrigger.BUTTON, 0)
  }

  @State holdingStatus: HoldingHandStatus = appStore.settings.holdingHand as HoldingHandStatus
  @State holdingDetected: boolean = false

  @Prop @Watch('onThreadChanged') threadTid: string = ''
  /** 路由请求的初始页码。 */
  @Prop threadPage: number = 1
  @Prop threadPid: string = ''
  /** 路由带来的初始「只看楼主」状态（递进树页切换阅读方式时沿用）。 */
  @Prop authorOnlyInit: boolean = false
  /** 路由带来的初始楼主 uid（只看楼主首屏服务端过滤用）。 */
  @Prop authorIdInit: string = ''
  /** 路由带来的初始楼主稳定作者标识（匿名帖只看楼主本地过滤用）。 */
  @Prop authorKeyInit: string = ''
  /** 打开帖子的路由来源（ThreadSource 枚举值），用于运行态诊断。 */
  @Prop threadSource: string = ''
  @Prop @Watch('onScrollToPid') navEntryId: number = 0
  @State isLoading: boolean = true
  @State hasError: boolean = false
  @State errorMsg: string = ''
  private postsDataSource: PostInfoDataSource = new PostInfoDataSource()
  @State displayPage: number = 1
  @State refreshingReplies: boolean = false
  @State private slideX: number = 0
  @State private resumeSpace: number = 0
  @State private listWidth: number = 0
  @State private panes: ThreadPane[] = []
  @State private activeId: number = 0
  private paneSequence: number = 0
  private slideGeneration: number = -1
  private settling: boolean = false
  private resumePid: string = ''
  private opening: number = 0
  private pageRequests: Map<number, Promise<ThreadResult>> = new Map()
  private pagePositions: Map<number, FloorPosition> = new Map()
  @State isLoadingMore: boolean = false
  @State isLoadingPrevious: boolean = false
  @State authorOnly: boolean = false
  @State favoriteState: FavoriteMembershipState = FavoriteMembershipState.UNKNOWN
  /** 主题收藏关系变更版本号。 */
  @StorageProp('favoriteTopicVersion') @Watch('onFavoriteTopicVersionChange') favoriteTopicVersion: number = 0
  /** 帖子翻页模式/滑页开关版本号（设置生效值变化或设置重置时递增）。 */
  @StorageProp('threadPagingVersion') @Watch('onThreadPagingVersionChange') threadPagingVersion: number = 0
  @State threadSubject: string = '帖子'
  @State threadFid: number = 0
  @State threadAuthorId: string = ''
  /**
   * 楼主（主题作者）的**稳定作者标识**：普通帖是 uid 数字串，匿名帖是
   * `#anony_<32 位十六进制>` 编码名（见 `PostInfo.authorKey`）。
   *
   * 楼主标记与「只看楼主」的客户端过滤必须用它：匿名帖的 uid 是页面局部合成号
   * （`-1`、`-2`…，逐页重排），拿它跨页比较认不出楼主的匿名回复，还会把撞号的
   * 其他匿名用户误标成楼主。
   */
  @State threadAuthorKey: string = ''
  /** 是否已取得可用于比较的楼主标识（`threadAuthorKey` 本身可能合法地等于 uid 串）。 */
  private hasThreadAuthorKey: boolean = false
  @State votedUpPids: Set<string> = new Set()
  @State votedDownPids: Set<string> = new Set()
  @StorageProp('statusBarHeight') statusBarHeight: number = 0
  @StorageProp('navBarHeight') navBarHeight: number = 0
  /** 标题栏渐变模糊与偏色的滚动联动进度。 */
  @State titleScrollEffectProgress: number = 0
  /** 标题栏滚动效果状态的延迟同步任务（避免在布局/渲染回调中直接修改 @State）。 */
  private titleEffectSyncTimer: number = -1
  /** 黑名单变更版本号。 */
  @StorageProp('blacklistVersion') @Watch('onBlacklistVersionChange') blacklistVersion: number = 0
  /**
   * 当前生效明暗色模式。
   *
   * 页码输入框的键盘沉浸样式须跟随**应用主题**（而非系统模式），否则应用固定主题与
   * 系统模式相反时键盘配色错配（见 `KeyboardAppearanceUtils` 文件头）。
   */
  @StorageProp('effectiveColorMode') effectiveColorMode: string = 'light'
  @State showPagePicker: boolean = false
  /** 帖子入口可用的 AI 任务（用于选择弹窗）。 */
  @State aiTasks: AiAgentPreset[] = []
  /** AI 任务选择弹窗控制器。 */
  private aiTaskDialogController?: CustomDialogController
  /** 待处理的楼层（弹窗选择任务后使用）。 */
  private aiTaskPost: PostInfo | null = null
  /** 保存帖子对话框控制器（更多菜单「保存帖子」入口）。 */
  private saveDialogController?: CustomDialogController
  /** 跟踪帖子更新对话框控制器（更多菜单「跟踪帖子更新」入口）。 */
  private trackDialogController?: CustomDialogController
  /** 「递进树」一次性引导弹窗控制器（首次打开帖子时展示一次）。 */
  private treeGuideDialogController?: CustomDialogController
  /** 引用楼层弹窗栈：首层使用页面遮罩，嵌套层逐层让位遮罩，离页/切帖统一关闭。 */
  private quoteDialogStack: QuoteDialogStack = new QuoteDialogStack()
  /** 「递进树」一次性引导是否已判定过（同一页面实例只判定一次）。 */
  private treeGuideChecked: boolean = false
  /** 跟踪对话框选中的跟踪时长（天），由 ThreadTrackContent 回写。 */
  @State private trackKeepDays: number = TRACK_DEFAULT_KEEP_DAYS
  /**
   * 跟踪列表版本号（新增/移除/检查到更新时变化）。
   *
   * 只用于建立响应式依赖：跟踪状态变化 → 本面板重绘 → `PanelNavBar` 拿到新的
   * `menuItemsProvider` → 再次展开菜单时「跟踪帖子更新」的激活态必然是最新值。
   */
  @StorageProp('trackedThreadVersion') trackedThreadVersion: number = 0
  /** 保存帖子弹窗：页范围是否合法（由 SaveThreadContent 回写）。 */
  @State private saveRangeValid: boolean = false
  /** 保存帖子弹窗：选定起始页（由 SaveThreadContent 回写，非法为 -1）。 */
  @State private saveStartPage: number = -1
  /** 保存帖子弹窗：选定结束页（由 SaveThreadContent 回写，非法为 -1）。 */
  @State private saveEndPage: number = -1
  private pagePickerTotalPages: number = 0
  private pagePickerCurrentPage: number = 0
  private pagePickerOnSelect: ((page: number) => void) | null = null
  /** 页码选择器输入框当前文本（仅页数多时显示，用于直达任意中间页）。 */
  private pagePickerInput: string = ''
  private scroller: Scroller = new Scroller()
  /** List 当前视口高度，用于将固定 vp 标题区换算为渐变模糊比例。 */
  @State listViewportHeight: number = 1

  /**
   * 按 List 的绝对滚动偏移同步标题栏视觉效果。
   *
   * `onDidScroll` 上报的是帧间增量，不能直接用作标题栏状态；滚动进度在前 20vp
   * 内从 0 线性变化到 1，回到顶部或发生顶部回弹时归零。
   */
  private syncTitleScrollEffect(): void {
    const progress: number = TitleScrollEffect.getProgress(
      this.scroller.currentOffset().yOffset,
      this.statusBarHeight
    )
    if (TitleScrollEffect.shouldUpdateProgress(this.titleScrollEffectProgress, progress)) {
      this.titleScrollEffectProgress = progress
    }
  }

  /**
   * 把标题栏状态更新延后到下一轮任务。
   *
   * `onDidScroll` / 新窗格 `onAppear` 可能在布局或渲染过程中同步触发；此处直接写
   * `titleScrollEffectProgress` 会被 ArkUI 判为 “state changed during render”。
   */
  private scheduleTitleScrollEffectSync(): void {
    if (this.titleEffectSyncTimer >= 0) {
      return
    }
    this.titleEffectSyncTimer = setTimeout((): void => {
      this.titleEffectSyncTimer = -1
      if (!this.listMounted) {
        return
      }
      this.syncTitleScrollEffect()
    }, 0)
  }

  /**
   * 获取正文渐变模糊的空间停靠点。
   *
   * 标题区内保持最大模糊，标题底部以下 32vp 连续衰减到零；最后一个停靠点
   * 固定为 1，确保不同窗口高度下的位置严格递增。
   *
   * @returns 渐变模糊强度与位置组成的停靠点
   */
  private getTitleBlurStops(): FractionStop[] {
    return TitleScrollEffect.getBlurStops(this.listViewportHeight, this.statusBarHeight)
  }

  /** onScrollIndex 最近上报的首个可见列表项下标，用于判断是否靠近顶部。 */
  private lastScrollStart: number = 0
  private lastScrollCenter: number = 0

  /** onScrollIndex 最近上报的末个可见列表项下标，用于判断是否靠近底部。 */
  private lastScrollEnd: number = 0

  /**
   * 阅读进度记录的延迟保存计时器。
   * 滚动过程中节流记录（滚动停顿后落盘），离开页面时立即补记一次。
   */
  private progressRecordTimer: number = -1

  /** 尚未交给帖子接口定位的路由目标楼层。 */
  private pendingTargetPid: string = ''

  /** 整页未命中目标 pid 后是否已发起单帖兜底请求，防止重复兜底。 */
  private singlePostFallback: boolean = false

  /**
   * 最近一次回复成功后静默刷新追加到窗口的新楼层 pid。
   * 「前往查看」优先于提交接口响应使用它——NGA 回复接口的响应不保证携带新楼层 pid，
   * 而刷新后追加到窗口末尾的最后一个帖子必然是新回复楼层。
   */
  private lastRepliedPid: string = ''

  /** 「前往查看」且无已知 pid 时，定位到服务端末页最后一个楼层。 */
  private pendingTargetLastPost: boolean = false

  /** 最近一次成功编辑的快照，用于防止静默刷新用旧缓存覆盖乐观更新正文。 */
  private lastEditSnapshot: EditSnapshot | null = null

  /** 单帖兜底前整页窗口的真实总页数（单帖视图 __ROWS=1 会把 totalPages 重置为 1）。 */
  private fallbackPrevTotalPages: number = 0

  /** 单帖兜底前记录的被引楼层所在页（单帖视图 __PAGE=1，用于恢复显示页）。 */
  private fallbackPrevPage: number = 0

  @State mgr: ThreadPaginationManager = new ThreadPaginationManager()

  /** 每个预取页对应的会话代际，用于去重并隔离重置前后的请求。 */
  private prefetchGenerationByPage: Map<number, number> = new Map()

  /** 最近一次替换加载的目标页，用于失败重试。 */
  private lastReplacePage: number = 1

  /** 替换加载完成后是否仍等待 List 挂载并执行定位。 */
  private listNavigationPending: boolean = false

  /** 待执行 List 定位所属的分页会话代际。 */
  private listNavigationGeneration: number = -1

  /** 待定位页面，用于诊断请求页与服务端实际页差异。 */
  private listNavigationPage: number = 1

  /** 待定位楼层；空字符串表示定位到页面开头。 */
  private listNavigationPid: string = ''

  /** 是否已经为当前 List 导航安排下一帧任务。 */
  private listNavigationScheduled: boolean = false

  /** 当前 List 是否已经挂载并与 Scroller 建立绑定。 */
  private listMounted: boolean = false

  /** 前插帖子后是否仍等待恢复原可见帖子锚点。 */
  private prependAnchorPending: boolean = false

  /** 前插锚点所属的分页会话代际。 */
  private prependAnchorGeneration: number = -1

  /** 前插前首个可见帖的 pid。 */
  private prependAnchorPid: number = -1

  /** 前插前锚点帖子相对 List 顶部的纵向位置。 */
  private prependAnchorOffset: number = 0

  /** 触发前插的页面，用于运行态诊断。 */
  private prependAnchorPage: number = 1

  /** 是否已经为当前前插锚点安排恢复任务。 */
  private prependAnchorScheduled: boolean = false

  @State loadingContentOpacity: number = 0
  private loadingDelayTimer: number = -1

  private holdingMonitor: HoldingHandMonitor = new HoldingHandMonitor()

  /**
   * 握持状态变化回调：首次检测直接生效，后续变化带 300ms 动画过渡，
   * 状态持久化由 {@link HoldingHandMonitor} 完成。
   *
   * @param data - 新的握持状态
   */
  private onHoldingChanged(data: HoldingHandStatus): void {
    if (this.holdingDetected) {
      this.getUIContext()?.animateTo({ duration: 300, curve: Curve.EaseInOut }, (): void => {
        this.holdingStatus = data
      })
    } else {
      this.holdingStatus = data
      this.holdingDetected = true
    }
  }

  @StorageProp('manualGripSide') @Watch('syncGripMode') private manualGripSide: number = 0

  private syncGripMode(): void {
    this.stopHoldingHandMonitoring()
    this.startHoldingHandMonitoring()
  }

  private startHoldingHandMonitoring(): void {
    // 手动选择仅用于当前显示，保留上一次传感器读数供重新开启智感握姿时使用。
    this.holdingStatus = (this.manualGripSide || appStore.settings.holdingHand) as HoldingHandStatus
    if (this.manualGripSide) return
    this.holdingMonitor.start((data: HoldingHandStatus): void => {
      this.onHoldingChanged(data)
    })
  }

  private stopHoldingHandMonitoring(): void {
    this.holdingMonitor.stop()
  }

  private showProfileCard(uid: string, screenX: number, screenY: number): void {
    openProfileCardAt(this.getUIContext(), uid, screenX, screenY)
  }

  private hasInitiallyLoaded: boolean = false

  aboutToAppear(): void {
    this.pagingDisposed = false
    this.pagingModeReady = false
    this.appliedThreadNavMode = appStore.settings.threadNavMode
    this.appliedSwipePaging = this.canSwipePage()
    this.pagingModeReady = true
    this.hasInitiallyLoaded = true
    const initialPage: number = Math.max(this.threadPage, 1)
    this.pendingTargetPid = this.threadPid
    this.singlePostFallback = false
    /* 新出现/复用打开新帖：上一个会话的编辑快照不适用，避免把旧保护套到新窗口。 */
    this.lastEditSnapshot = null
    this.displayPage = initialPage
    // 楼主身份与 UI 状态同寿命：组件实例被复用打开另一个 tid 时（ArkUI 复用同一实例），
    // 残留的旧帖楼主标识会把新帖楼层误标成楼主。先从路由声明的楼主身份重建
    // （递进树页切换阅读方式时携带，保证「只看楼主」首屏就能过滤），其余由首屏响应补齐。
    this.threadAuthorId = this.authorIdInit
    this.threadAuthorKey = this.authorKeyInit
    this.hasThreadAuthorKey = isAuthorKeyUsable(this.authorKeyInit)
    // 「只看楼主」由路由声明（递进树页切换阅读方式时沿用），默认关闭；
    // 但若同时没有可用的楼主身份（树页 threadInfo 缺失时可能发生），不能只亮着菜单却不过滤
    this.authorOnly = this.authorOnlyInit && this.hasUsableAuthorIdentityInit()
    logger.info(
      'thread open tid=%{public}s page=%{public}d pid=%{public}s source=%{public}s',
      this.threadTid, initialPage, this.threadPid, this.threadSource
    )
    if (this.threadTid) {
      this.openThread(initialPage)
    }
    this.syncFavoriteState()
    appStore.favoriteStore.ensureFolders()
    this.loadPersistedVotes()
    this.startHoldingHandMonitoring()
  }

  aboutToDisappear(): void {
    this.pagingDisposed = true
    /* 先作废在途刷新：销毁后旧刷新 finally 不得再清状态或调度预热 */
    this.invalidateRefresh()
    /* 离页清理编辑快照：页面实例被复用时旧帖的待确认编辑不得套到新帖窗口。 */
    this.lastEditSnapshot = null
    /* 投票记录异步加载作废：离页后旧结果不得再写 votedUpPids/votedDownPids。 */
    this.voteLoadToken++
    /* 离页时先收掉所有正文选区（文本选区可能属于任意楼层，且 API 26 默认不随外部触摸清除）；
       此时子组件仍在树上，控制器可安全清选区。 */
    dismissContentSelections()
    /*
     * 先补记最终阅读位置：此时活动 pane 的 `pendingRestore` 仍有效（恢复 20ms 窗口内离页
     * 不会误记旧/默认索引，`recordReadingProgress` 会因 `isActivePaneRestoring()` 跳过）；
     * 再清 pane（同时递增 `paneRestoreToken`）并清理其余资源。顺序不能颠倒。
     */
    this.recordReadingProgress()
    this.clearSwipePages()
    clearTimeout(this.progressRecordTimer)
    this.progressRecordTimer = -1
    // 使在途的进度恢复读取失效：页面销毁后不得继续在已销毁组件上执行恢复定位
    this.opening++
    this.stopHoldingHandMonitoring()
    clearTimeout(this.loadingDelayTimer)
    this.loadingDelayTimer = -1
    clearTimeout(this.titleEffectSyncTimer)
    this.titleEffectSyncTimer = -1
    this.prefetchGenerationByPage.clear()
    this.listNavigationPending = false
    this.listNavigationScheduled = false
    this.listNavigationGeneration = -1
    this.listNavigationPid = ''
    this.listMounted = false
    this.prependAnchorPending = false
    this.prependAnchorGeneration = -1
    this.prependAnchorPid = -1
    this.prependAnchorOffset = 0
    this.prependAnchorScheduled = false
    this.quoteDialogStack.closeAll()
    this.mgr.reset()
    this.saveDialogController = undefined
    this.trackDialogController = undefined
    this.treeGuideDialogController = undefined
  }

  private onThreadChanged(): void {
    if (!this.hasInitiallyLoaded) {
      this.hasInitiallyLoaded = true
      return
    }
    this.invalidateRefresh()
    /* 切帖清理旧帖的编辑快照：旧帖的乐观正文/待确认编辑不再属于新帖子窗口。 */
    this.lastEditSnapshot = null
    this.voteLoadToken++
    /* 同一页面实例切到另一帖子前，收掉旧帖的文本选区与识图选区。 */
    dismissContentSelections()
    this.quoteDialogStack.closeAll()
    /* 切换帖子前补记旧帖的最终阅读位置（此时 mgr.posts 仍是旧帖数据、活动 pane 的恢复事务仍有效） */
    this.recordReadingProgress()
    /*
     * 立即清 pane 并递增恢复代际：openThread 可能先 await 进度读取，期间旧 pane 的恢复
     * 定时器不得再改写 lastScroll*、displayPage 或进度。
     */
    this.clearSwipePages()
    clearTimeout(this.progressRecordTimer)
    this.progressRecordTimer = -1
    clearTimeout(this.titleEffectSyncTimer)
    this.titleEffectSyncTimer = -1
    this.opening++
    const initialPage: number = Math.max(this.threadPage, 1)
    this.pendingTargetPid = this.threadPid
    this.singlePostFallback = false
    this.fallbackPrevTotalPages = 0
    this.fallbackPrevPage = 0
    this.lastRepliedPid = ''
    this.pendingTargetLastPost = false
    this.displayPage = initialPage
    this.isLoading = true
    this.isLoadingMore = false
    this.isLoadingPrevious = false
    this.hasError = false
    this.authorOnly = this.authorOnlyInit && this.hasUsableAuthorIdentityInit()
    // 楼主身份随帖子切换重置：旧帖的稳定标识（尤其匿名帖的 `#anony_` 键）继续参与
    // 比较会把新帖楼层误标成楼主；这里先从路由声明的身份重建（树页切换时携带），
    // 其余由新帖首页响应补齐
    this.threadAuthorId = this.authorIdInit
    this.threadAuthorKey = this.authorKeyInit
    this.hasThreadAuthorKey = isAuthorKeyUsable(this.authorKeyInit)
    this.syncFavoriteState()
    this.votedUpPids = new Set()
    this.votedDownPids = new Set()
    this.openThread(initialPage)
    this.loadPersistedVotes()
  }

  // ============== 阅读进度记录与恢复 ==============

  /**
   * 阅读进度记录是否有效（开关开启、已登录、非单帖兜底视图且非离线存档模式）。
   *
   * 离线存档模式（ThreadSource.SAVED）不享受进度保存：本地快照与在线阅读
   * 位置语义不同，恢复/记录都会造成误导。
   *
   * @returns 是否可以记录
   */
  private shouldRecordProgress(): boolean {
    return appStore.settings.recordReadingProgress &&
      appStore.auth.uid.length > 0 &&
      !this.singlePostFallback &&
      !this.isSavedSource()
  }

  /**
   * 滚动过程中节流调度一次进度记录（停顿后落盘，避免高频写入）。
   */
  private scheduleProgressRecord(): void {
    if (!this.shouldRecordProgress()) return
    clearTimeout(this.progressRecordTimer)
    this.progressRecordTimer = setTimeout((): void => {
      this.progressRecordTimer = -1
      this.recordReadingProgress()
    }, 800)
  }

  /**
   * 记录当前阅读位置：默认记录视口中心，自动恢复时记录顶部可见楼层，
   * 记录其页码与 pid（楼层级，不记录像素偏移）。
   *
   * tid 取锚点楼自身 tid：切换帖子（onThreadChanged）补记旧帖时，this.threadTid 已是新帖值，
   * 而 mgr.posts 仍是旧帖数据，必须用楼层 tid 才能记到旧帖名下；HTML 解析结果中的 __CURRENT_TID
   * 提取失败时楼层 tid 可能为 0，此时回退路由参数 this.threadTid 兜底。
   */
  private recordReadingProgress(): void {
    if (!this.shouldRecordProgress() || this.listNavigationPending || this.isActivePaneRestoring()) return
    const postCount: number = this.mgr.posts.length
    if (postCount <= 0 || this.mgr.totalPages <= 0) return
    const anchor = appStore.settings.autoResumeReading ? this.lastScrollStart : this.lastScrollCenter
    const anchorIndex: number = Math.max(0, Math.min(anchor, postCount - 1))
    const entry = new ReadingProgressEntry()
    const postTid: number = this.mgr.posts[anchorIndex].tid
    entry.tid = postTid > 0 ? String(postTid) : this.threadTid
    entry.page = this.mgr.getDisplayPage(anchorIndex)
    entry.pid = this.mgr.posts[anchorIndex].pid
    appStore.saveReadingProgress(appStore.auth.uid, entry)
  }

  /** 默认并行查询进度并提示，自动恢复时先查进度，只请求目标页。路由明确指定页码或楼层时优先遵循路由。 */
  private async openThread(page: number): Promise<void> {
    const tid = this.threadTid
    const uid = appStore.auth.uid
    this.barHidden = false
    this.resumePid = ''
    if (this.shouldRecordProgress() && !this.threadPid && page === 1 && canResumeReadingProgress(this.threadSource)) {
      const auto = appStore.settings.autoResumeReading
      if (auto) {
        this.mgr.reset()
      } else {
        this.loadPosts(page, ThreadLoadMode.REPLACE)
      }
      // 首屏替换会更新代际，在启动加载后再记录，避免误丢同一帖的进度提示。
      const ticket = this.opening
      let entry: ReadingProgressEntry | null = null
      try {
        entry = await appStore.getReadingProgress(uid, tid)
      } catch (error) {
        logger.warn('读取阅读进度失败 %{public}s', formatError(error))
      }
      if (ticket !== this.opening || tid !== this.threadTid) return
      if (entry && entry.tid === tid && entry.pid >= 0 && entry.page >= 1 &&
        appStore.auth.uid === uid && this.shouldRecordProgress()) {
        if (!auto) {
          if (this.mgr.posts.length > 0 && this.lastScrollStart > 0) return
          const saved: ReadingProgressEntry = entry
          appStore.showToastAction('检测到上次阅读进度', '前往查看', (): void => {
            if (ticket !== this.opening || tid !== this.threadTid || appStore.auth.uid !== uid ||
              !this.shouldRecordProgress()) return
            this.applyReadingResume(saved)
          })
          return
        }
        page = entry.page
        this.resumePid = String(entry.pid)
        this.pendingTargetPid = this.resumePid
      }
      if (!auto) return
    }
    this.loadPosts(page, ThreadLoadMode.REPLACE)
  }

  private applyReadingResume(entry: ReadingProgressEntry): void {
    logger.info(
      'progress resume tid=%{public}s page=%{public}d pid=%{public}d gen=%{public}d',
      this.threadTid, entry.page, entry.pid, this.mgr.getGeneration()
    )
    this.pendingTargetPid = String(entry.pid)
    this.singlePostFallback = false
    this.pendingTargetLastPost = false
    this.fallbackPrevTotalPages = 0
    this.fallbackPrevPage = 0
    // 锚点楼层已在当前窗口且 List 已挂载：直接页内定位，不重新请求。
    // 未挂载时 scrollToIndex 静默无效（THREAD_DESIGN §4.4），必须落入下方 REPLACE 事务
    if (this.listMounted && this.mgr.posts.length > 0 && this.mgr.findPostIndex(entry.pid) >= 0) {
      const positioned: boolean = this.scrollToPid(String(entry.pid))
      if (positioned) {
        this.pendingTargetPid = ''
        appStore.showToast('已恢复上次阅读位置')
        return
      }
    }
    // 跨页恢复：REPLACE 会推进代际，使在途的初始加载请求作废，定位由列表导航事务完成
    this.loadPosts(entry.page, ThreadLoadMode.REPLACE)
  }

  /**
   * 响应黑名单变化，保留楼层结构并即时刷新内容遮蔽状态。
   */
  private onBlacklistVersionChange(): void {
    applyBlacklistStateToPosts(this.mgr.posts, appStore.settingsStore.getBlacklistIds())
  }

  /**
   * 响应主题收藏关系变化并刷新当前帖子收藏状态。
   */
  private onFavoriteTopicVersionChange(): void {
    this.syncFavoriteState()
  }

  /**
   * 从全局收藏 Store 同步当前帖子收藏状态。
   */
  private syncFavoriteState(): void {
    this.favoriteState = this.threadTid.length > 0
      ? appStore.favoriteStore.getTopicFavoriteState(this.threadTid)
      : FavoriteMembershipState.UNKNOWN
  }

  /**
   * 获取当前可显示的主题标题。
   *
   * @returns 屏蔽作者时返回占位文案，否则返回原主题标题
   */
  private getVisibleThreadSubject(): string {
    // 显式读取 blacklistVersion 建立响应式依赖：屏蔽名单变化后本页要重绘、
    // 标题要重新按规则计算（文案规则本身见 ThreadPostUtils.visibleThreadSubject）。
    const authorBlocked: boolean = this.blacklistVersion >= 0 &&
      appStore.settingsStore.isBlacklisted(this.threadAuthorId)
    return visibleThreadSubject(this.threadSubject, authorBlocked, this.isSavedSource())
  }

  private async loadPersistedVotes(): Promise<void> {
    const token: number = ++this.voteLoadToken
    const tid: string = this.threadTid
    const uid: string = appStore.auth.uid
    clearAllVoteSnapshots()
    if (!appStore.auth.isAuthenticated) return
    const result = await appStore.loadVoteRecord(uid, tid)
    /*
     * 快速切帖 / 离页 / 换号后旧结果必须丢弃：否则旧帖的已投集合会覆盖新帖，
     * 之后点赞时按错误的 `wasUp/wasDown` 计算 VoteSync 的 score delta。
     */
    if (token !== this.voteLoadToken || tid !== this.threadTid || uid !== appStore.auth.uid ||
      !appStore.auth.isAuthenticated) return
    this.votedUpPids = result[0]
    this.votedDownPids = result[1]
  }

  /**
   * 将目标楼层瞬时定位到视口中央。
   */
  private onScrollToPid(): void {
    if (this.threadPid.length === 0 || this.mgr.posts.length === 0) {
      return
    }
    const positioned: boolean = this.scrollToPid(this.threadPid)
    logger.info(
      'floor-nav direct tid=%{public}s pid=%{public}s positioned=%{public}s gen=%{public}d window=%{public}d-%{public}d',
      this.threadTid, this.threadPid, String(positioned), this.mgr.getGeneration(),
      this.mgr.loadedPageStart, this.mgr.loadedPageEnd
    )
  }

  /**
   * 按 pid 将楼层定位到视口中央。
   *
   * @param pid - 目标楼层 pid
   * @returns 是否找到并发出了定位命令
   */
  private scrollToPid(pid: string): boolean {
    const pidNumber: number = parseInt(pid, 10)
    const postIndex: number = this.mgr.findPostIndex(pidNumber)
    if (postIndex < 0) {
      return false
    }
    this.scroller.scrollToIndex(postIndex, false, ScrollAlign.CENTER)
    return true
  }

  /**
   * 处理底部分页控件发起的页面跳转。
   *
   * @param targetPage - 目标页
   * @param source - 跳页来源
   */
  private navigateToPage(targetPage: number, source: PageNavigationSource): void {
    const boundedPage: number = Math.max(1, Math.min(targetPage, this.mgr.totalPages))
    logger.info(
      'page-nav request source=%{public}s tid=%{public}s display=%{public}d target=%{public}d bounded=%{public}d ' +
        'gen=%{public}d window=%{public}d-%{public}d visible=%{public}d-%{public}d',
      this.getNavigationSourceName(source), this.threadTid, this.displayPage, targetPage, boundedPage,
      this.mgr.getGeneration(), this.mgr.loadedPageStart, this.mgr.loadedPageEnd,
      this.lastScrollStart, this.lastScrollEnd
    )
    if (source === PageNavigationSource.PAGER_BUTTON && boundedPage === this.displayPage) {
      if (!this.listMounted || this.listNavigationPending || this.prependAnchorPending ||
        this.settling || this.slideX !== 0 || this.isLoading) return
      this.resumeTicket++
      dismissContentSelections()
      // 无缝模式可能已前插其他页，此时只回到所点页的第一楼。
      const first = this.mgr.pageOfIndex.indexOf(boundedPage)
      if (first > 0) {
        this.scroller.scrollToIndex(first, true, ScrollAlign.START)
      } else {
        // 按滚动距离换算速度，长页也约 260ms 回顶，边界由列表自身处理。
        const distance = this.scroller.currentOffset().yOffset +
          TitleScrollEffect.getContentStartOffset(this.statusBarHeight)
        this.scroller.scrollEdge(Edge.Top, { velocity: Math.max(600, distance / 0.26) })
      }
      return
    }
    // 用户主动跳页不再携带路由进入时的目标楼层意图
    this.pendingTargetPid = ''
    this.singlePostFallback = false
    // 一并清除「前往查看」的末页末项定位意图，防止在途退化 REPLACE 被本次跳页误消费
    this.pendingTargetLastPost = false
    this.fallbackPrevTotalPages = 0
    this.fallbackPrevPage = 0
    this.loadPosts(boundedPage, ThreadLoadMode.REPLACE)
  }

  /**
   * 返回可读的跳页来源名称。
   *
   * @param source - 跳页来源
   * @returns 日志名称
   */
  private getNavigationSourceName(source: PageNavigationSource): string {
    return source === PageNavigationSource.PAGE_PICKER ? 'page-picker' : 'pager-button'
  }

  /**
   * 返回可读的加载模式名称。
   *
   * @param mode - 加载模式
   * @returns 日志名称
   */
  private getLoadModeName(mode: ThreadLoadMode): string {
    if (mode === ThreadLoadMode.REPLACE) return 'replace'
    if (mode === ThreadLoadMode.APPEND) return 'append'
    return 'prepend'
  }

  /**
   * 为替换加载登记 List 挂载后的定位意图。
   *
   * @param generation - 分页会话代际
   * @param page - 服务端实际页码
   * @param pid - 目标楼层 pid
   */
  private prepareListNavigation(generation: number, page: number, pid: string): void {
    this.listNavigationPending = true
    this.listNavigationScheduled = false
    this.listNavigationGeneration = generation
    this.listNavigationPage = page
    this.listNavigationPid = pid
    logger.info(
      'list-nav prepared tid=%{public}s page=%{public}d pid=%{public}s gen=%{public}d posts=%{public}d',
      this.threadTid, page, pid, generation, this.mgr.posts.length
    )
  }

  /**
   * 取消指定会话尚未执行的 List 定位。
   *
   * @param generation - 分页会话代际
   * @param reason - 取消原因
   */
  private cancelListNavigation(generation: number, reason: string): void {
    if (this.listNavigationGeneration !== generation) return
    logger.warn(
      'list-nav cancel tid=%{public}s page=%{public}d pid=%{public}s gen=%{public}d reason=%{public}s',
      this.threadTid, this.listNavigationPage, this.listNavigationPid, generation, reason
    )
    this.listNavigationPending = false
    this.listNavigationScheduled = false
    this.listNavigationGeneration = -1
    this.listNavigationPid = ''
  }

  /**
   * 在 List 挂载后安排下一帧定位，确保 Scroller 已绑定到真实组件。
   */
  private scheduleListNavigation(): void {
    if (!this.listNavigationPending || this.listNavigationScheduled || !this.listMounted) return
    const generation: number = this.listNavigationGeneration
    this.listNavigationScheduled = true
    logger.info(
      'list-nav schedule tid=%{public}s page=%{public}d pid=%{public}s gen=%{public}d',
      this.threadTid, this.listNavigationPage, this.listNavigationPid, generation
    )
    setTimeout((): void => {
      if (this.listNavigationGeneration !== generation) {
        return
      }
      this.listNavigationScheduled = false
      if (!this.listMounted) {
        logger.info(
          'list-nav wait-mount tid=%{public}s page=%{public}d pid=%{public}s gen=%{public}d',
          this.threadTid, this.listNavigationPage, this.listNavigationPid, generation
        )
        return
      }
      this.applyListNavigation(generation)
    }, 0)
  }

  /**
   * 执行已经完成挂载的 List 定位，并恢复滚动分页协调。
   *
   * @param generation - 定位所属的分页会话代际
   */
  private applyListNavigation(generation: number): void {
    if (!this.listNavigationPending || generation !== this.mgr.getGeneration()) {
      logger.warn(
        'list-nav discard tid=%{public}s pendingGen=%{public}d currentGen=%{public}d pending=%{public}s',
        this.threadTid, generation, this.mgr.getGeneration(), String(this.listNavigationPending)
      )
      return
    }
    const targetPid: string = this.listNavigationPid
    let positioned: boolean = false
    let targetIndex: number = 0
    if (targetPid.length > 0) {
      const pidNumber: number = parseInt(targetPid, 10)
      const postIndex: number = this.mgr.findPostIndex(pidNumber)
      if (postIndex >= 0) {
        targetIndex = postIndex
        if (this.resumePid === targetPid) {
          this.lastScrollStart = postIndex
          const ticket = ++this.resumeTicket
          alignReadingAnchor(this.scroller, postIndex, TitleScrollEffect.getContentStartOffset(this.statusBarHeight),
            (): boolean => ticket === this.resumeTicket && this.listMounted && generation === this.mgr.getGeneration(),
            (gap: number): void => { this.resumeSpace = gap })
          positioned = true
        } else {
          positioned = this.scrollToPid(targetPid)
        }
      }
    }
    const restoring = this.resumePid.length > 0 && this.resumePid === targetPid
    this.resumePid = ''
    if (!positioned && restoring) {
      // 已删除的进度锚点回退到记录页页首，继续正常的翻页缓存与预加载。
      this.scroller.scrollToIndex(0, false, ScrollAlign.START)
      positioned = true
    }
    if (!positioned && targetPid.length > 0 && !this.singlePostFallback) {
      // 整页未命中目标楼层（页码过期或楼层被删）：发起一次单帖兜底请求，
      // 服务端返回仅含目标楼的单帖视图，其内必含该 pid。
      this.listNavigationPending = false
      this.listNavigationScheduled = false
      this.listNavigationGeneration = -1
      this.listNavigationPid = ''
      this.singlePostFallback = true
      this.fallbackPrevTotalPages = this.mgr.totalPages
      this.fallbackPrevPage = this.listNavigationPage
      logger.warn(
        'list-nav fallback tid=%{public}s pid=%{public}s page=%{public}d gen=%{public}d',
        this.threadTid, targetPid, this.listNavigationPage, generation
      )
      this.loadPosts(1, ThreadLoadMode.REPLACE)
      return
    }
    if (!positioned && targetPid.length > 0) {
      // 单帖兜底已尝试仍失败（服务端返回空或该楼层已删除）
      appStore.showToast(THREAD_FLOOR_MISSING_ERROR)
    }
    if (!positioned) {
      this.scroller.scrollToIndex(0, false, ScrollAlign.START)
      positioned = true
    }
    this.listNavigationPending = false
    this.listNavigationGeneration = -1
    this.listNavigationPid = ''
    this.pendingTargetPid = ''
    this.singlePostFallback = false
    if (this.fallbackPrevPage > 0) {
      this.displayPage = this.fallbackPrevPage
    }
    this.fallbackPrevTotalPages = 0
    this.fallbackPrevPage = 0
    logger.info(
      'list-nav applied tid=%{public}s page=%{public}d pid=%{public}s index=%{public}d positioned=%{public}s ' +
        'gen=%{public}d window=%{public}d-%{public}d',
      this.threadTid, this.listNavigationPage, targetPid, targetIndex, String(positioned), generation,
      this.mgr.loadedPageStart, this.mgr.loadedPageEnd
    )
    if (this.canSwipePage()) {
      setTimeout((): void => { this.warmSwipePages(this.displayPage, generation) }, 80)
    }
    this.scheduleReconcile(generation)
  }

  /**
   * 在提交上一页前记录当前首个可见帖子，作为数据前插后的稳定视口锚点。
   *
   * @param page - 即将提交的上一页页码
   * @returns 是否成功记录了可恢复的帖子锚点
   */
  private preparePrependAnchor(page: number): boolean {
    const postCount: number = this.mgr.posts.length
    if (postCount <= 0) return false
    const anchorListIndex: number = Math.max(0, Math.min(this.lastScrollStart, postCount - 1))
    const anchorPostIndex: number = anchorListIndex
    const anchorPid: number = this.mgr.posts[anchorPostIndex].pid
    let anchorOffset: number = 0
    try {
      anchorOffset = this.scroller.getItemRect(anchorListIndex).y
    } catch (error) {
      logger.warn(
        'prepend-anchor rect-failed tid=%{public}s page=%{public}d index=%{public}d error=%{public}s',
        this.threadTid, page, anchorListIndex, formatError(error)
      )
    }
    this.prependAnchorPending = true
    this.prependAnchorGeneration = this.mgr.getGeneration()
    this.prependAnchorPid = anchorPid
    this.prependAnchorOffset = anchorOffset
    this.prependAnchorPage = page
    this.prependAnchorScheduled = false
    logger.info(
      'prepend-anchor prepared tid=%{public}s page=%{public}d pid=%{public}d index=%{public}d ' +
        'offset=%{public}s gen=%{public}d visible=%{public}d-%{public}d',
      this.threadTid, page, anchorPid, anchorListIndex, String(anchorOffset),
      this.prependAnchorGeneration, this.lastScrollStart, this.lastScrollEnd
    )
    return true
  }

  /**
   * 取消尚未完成的前插锚点恢复。
   *
   * @param reason - 取消原因
   */
  private cancelPrependAnchor(reason: string): void {
    if (!this.prependAnchorPending) return
    logger.warn(
      'prepend-anchor cancel tid=%{public}s page=%{public}d pid=%{public}d gen=%{public}d reason=%{public}s',
      this.threadTid, this.prependAnchorPage, this.prependAnchorPid,
      this.prependAnchorGeneration, reason
    )
    this.prependAnchorPending = false
    this.prependAnchorGeneration = -1
    this.prependAnchorPid = -1
    this.prependAnchorOffset = 0
    this.prependAnchorScheduled = false
  }

  /**
   * 在前插数据完成布局后安排帖子锚点恢复。
   */
  private schedulePrependAnchorRestore(): void {
    if (!this.prependAnchorPending || this.prependAnchorScheduled || !this.listMounted) return
    const generation: number = this.prependAnchorGeneration
    this.prependAnchorScheduled = true
    setTimeout((): void => {
      if (!this.prependAnchorPending || generation !== this.prependAnchorGeneration) return
      if (!this.listMounted) {
        this.prependAnchorScheduled = false
        return
      }
      const anchorPostIndex: number = this.mgr.findPostIndex(this.prependAnchorPid)
      if (anchorPostIndex < 0) {
        this.cancelPrependAnchor('pid-missing')
        this.scheduleReconcile(generation)
        return
      }
      const targetListIndex: number = anchorPostIndex
      const contentStartOffset: number = NAV_BAR_H + this.statusBarHeight
      const restoreOffset: number = contentStartOffset - this.prependAnchorOffset
      const extraOffset: LengthMetrics = new LengthMetrics(restoreOffset)
      this.scroller.scrollToIndex(targetListIndex, false, ScrollAlign.START, { extraOffset: extraOffset })
      logger.info(
        'prepend-anchor restore tid=%{public}s page=%{public}d pid=%{public}d index=%{public}d ' +
          'offset=%{public}s restoreOffset=%{public}s gen=%{public}d',
        this.threadTid, this.prependAnchorPage, this.prependAnchorPid,
        targetListIndex, String(this.prependAnchorOffset), String(restoreOffset), generation
      )
      setTimeout((): void => {
        if (!this.prependAnchorPending || generation !== this.prependAnchorGeneration) return
        if (!this.listMounted) {
          this.prependAnchorScheduled = false
          return
        }
        const restoredPostIndex: number = this.mgr.findPostIndex(this.prependAnchorPid)
        const restoredListIndex: number = restoredPostIndex >= 0 ? restoredPostIndex : targetListIndex
        this.lastScrollStart = restoredListIndex
        this.lastScrollEnd = restoredListIndex
        if (restoredPostIndex >= 0) {
          this.displayPage = this.mgr.getDisplayPage(restoredPostIndex)
        }
        logger.info(
          'prepend-anchor applied tid=%{public}s page=%{public}d pid=%{public}d index=%{public}d ' +
            'display=%{public}d gen=%{public}d window=%{public}d-%{public}d',
          this.threadTid, this.prependAnchorPage, this.prependAnchorPid, restoredListIndex,
          this.displayPage, generation, this.mgr.loadedPageStart, this.mgr.loadedPageEnd
        )
        this.prependAnchorPending = false
        this.prependAnchorGeneration = -1
        this.prependAnchorPid = -1
        this.prependAnchorOffset = 0
        this.prependAnchorScheduled = false
        this.scheduleReconcile(generation)
      }, 0)
    }, 0)
  }

  /**
   * 根据最近一次可见范围协调双向加载。
   *
   * 帖子占据 `[0, postCount - 1]`，末项之后还有底部状态项。
   * 两个方向拥有独立的请求状态，因此跳页后同时靠近窗口两端时也可安全并行。
   */
  private reconcile(): void {
    if (this.refreshingReplies) return
    if (appStore.settings.threadNavMode === ThreadNavMode.PAGE) return
    if (this.listNavigationPending || this.prependAnchorPending) {
      if (logger.isVerbose()) {
        logger.verbose(
          'reconcile paused tid=%{public}s gen=%{public}d listNav=%{public}s prependAnchor=%{public}s ' +
            'visible=%{public}d-%{public}d',
          this.threadTid, this.mgr.getGeneration(), String(this.listNavigationPending),
          String(this.prependAnchorPending), this.lastScrollStart, this.lastScrollEnd
        )
      }
      return
    }
    const postCount: number = this.postsDataSource.totalCount()
    if (postCount <= 0) return
    const nextThreshold: number = Math.max(postCount - PAGE_LOAD_AHEAD_ITEMS, 0)
    if (logger.isVerbose()) {
      logger.verbose(
        'reconcile tid=%{public}s gen=%{public}d visible=%{public}d-%{public}d nextThreshold=%{public}d ' +
          'window=%{public}d-%{public}d posts=%{public}d nextLoading=%{public}s prevLoading=%{public}s',
        this.threadTid, this.mgr.getGeneration(), this.lastScrollStart, this.lastScrollEnd,
        nextThreshold, this.mgr.loadedPageStart, this.mgr.loadedPageEnd, postCount,
        String(this.isLoadingMore), String(this.isLoadingPrevious)
      )
    }
    if (this.lastScrollEnd >= nextThreshold) {
      this.tryLoadNext()
    }
    if (this.lastScrollStart < PAGE_LOAD_AHEAD_ITEMS) {
      this.tryLoadPrev()
    }
  }

  /**
   * 在当前会话的下一帧再次协调边界加载。
   *
   * 空页或完全重复页不会触发 LazyForEach 的索引变化，需要显式推进到下一相邻页。
   *
   * @param generation - 发起调度时的分页会话代际
   */
  private scheduleReconcile(generation: number): void {
    setTimeout((): void => {
      if (generation === this.mgr.getGeneration()) {
        this.reconcile()
      }
    }, 0)
  }

  /**
   * 构造页码选择器的数据源。
   *
   * 纯逻辑已下沉至 {@link buildPageArray}，本方法仅转发当前页选择器状态。
   *
   * @returns 页码与省略号哨兵组成的条目数组
   */
  private buildPageArray(): number[] {
    return buildPageArray(this.pagePickerTotalPages, this.pagePickerCurrentPage)
  }

  /**
   * 从页码选择器输入框读取页码并跳转。
   *
   * 仅在输入为 1..总页数 范围内的整数时生效，非法输入直接忽略。
   * 复用 {@link pagePickerOnSelect} 的回调（与点击页码按钮同一跳转入口）。
   */
  private jumpToPageByInput(): void {
    const raw: string = this.pagePickerInput.trim()
    if (raw.length === 0) {
      appStore.showToast('请输入页码')
      return
    }
    const parsed: number = parsePageInput(raw, this.pagePickerTotalPages)
    if (parsed < 0) {
      appStore.showToast('页码应在 1~' + this.pagePickerTotalPages + ' 之间')
      return
    }
    const target: number = parsed
    if (this.pagePickerOnSelect) {
      this.pagePickerOnSelect(target)
    }
    this.showPagePicker = false
  }

  private resumeTicket: number = 0

  private applyPageInfo(result: ThreadResult): void {
    if (result.threadInfo !== null) {
      const info: ThreadInfo = result.threadInfo
      this.threadSubject = unescapeHtml(info.subject) || '帖子'
      this.threadFid = info.fid
      if (info.authorid > 0 || this.threadAuthorId === '') {
        this.threadAuthorId = String(info.authorid)
      }
      // 楼主稳定标识只在"拿到主楼的那一页"采信并锁定：解析器仅在含主楼的页保证
      // 该键可靠（匿名帖非首页判不出时给空串）。这样即使首屏落在第 N 页，标记也只是
      // 暂时缺失，读到含主楼的页后立即补齐，不会锁死一个错误的楼主。
      const hasMainFloor: boolean = result.posts.some((item: PostInfo): boolean => item.lou === 0)
      if (!this.hasThreadAuthorKey && hasMainFloor && isAuthorKeyUsable(info.authorKey)) {
        this.threadAuthorKey = info.authorKey
        this.hasThreadAuthorKey = true
      }
    }
  }

  private recordPageOpen(result: ThreadResult): void {
    // 离线存档模式不写入浏览历史：历史条目后续会以在线通道打开，
    // 对已删除的存档帖子会形成永远加载失败的死链
    if (appStore.auth.isAuthenticated && !this.isSavedSource()) {
      appStore.addBrowseHistoryFromThread(appStore.auth.uid, result, this.threadTid)
    }
    // 被跟踪的帖子：打开即推进已读基准（离线存档来源不涉及在线跟踪）
    if (!this.isSavedSource()) {
      this.syncTrackedOnOpen()
    }
  }

  private clearSwipePages(): void {
    /*
     * 递增恢复代际并作废滚动回顶定位：旧 pane 已排队的 0/20ms 恢复定时器即使触发，
     * 也不得再改写 lastScroll*、displayPage 或进度（不能只依赖 pane.mounted）。
     */
    this.paneRestoreToken++
    this.resumeTicket++
    this.panes = []
    this.activeId = 0
    this.pageRequests.clear()
    this.pagePositions.clear()
  }

  private paneAt(page: number): ThreadPane | undefined {
    return this.panes.find((item: ThreadPane): boolean => item.page === page)
  }

  private canSwipePage(): boolean {
    return appStore.settings.swipePageEnabled && appStore.settings.threadNavMode === ThreadNavMode.PAGE
  }

  /**
   * 响应翻页模式 / 滑页开关变化（含隐藏页面：ActivityRouter 用 Stack 保留页面时不触发
   * aboutToDisappear，@StorageProp @Watch 仍会派发）。
   *
   * 只有生效值（navMode / canSwipe）真正改变才归一化：忽略设置重复写入、初始同步阶段与
   * SEAMLESS 下无效的 swipePageEnabled 变化。
   */
  private onThreadPagingVersionChange(): void {
    const navMode: string = appStore.settings.threadNavMode
    const canSwipe: boolean = this.canSwipePage()
    if (!hasThreadPagingModeChanged(this.appliedThreadNavMode, this.appliedSwipePaging, navMode, canSwipe)) {
      return
    }
    this.appliedThreadNavMode = navMode
    this.appliedSwipePaging = canSwipe
    if (!this.pagingModeReady || this.pagingDisposed || this.threadTid.length === 0) {
      return
    }
    this.normalizePagingModeForSettings(navMode, canSwipe)
  }

  /**
   * 把当前分页窗口收敛为新模式下的单页结构（运行中热切换）。
   *
   * 两种旧状态都必须重建：无缝模式的管理器窗口可能跨多页（SEAMLESS→PAGE+swipe 后
   * `preparePane` 会因 `mgr.isPageLoaded` 拒绝新建相邻 pane）；滑页模式可能残留邻页 pane
   * （PAGE→SEAMLESS 后邻页 pane 会与连续窗口重叠）。统一作废刷新、清理 pane/锚点/请求，
   * 再按当前 `displayPage`（钳制到有效页）以 REPLACE 重建单页窗口。
   *
   * @param navMode - 新的楼层导航模式
   * @param canSwipe - 新的是否滑页翻页（生效值）
   */
  private normalizePagingModeForSettings(navMode: string, canSwipe: boolean): void {
    this.invalidateRefresh()
    clearTimeout(this.progressRecordTimer)
    this.progressRecordTimer = -1
    if (this.isLoading || this.mgr.totalPages <= 0) {
      /*
       * 挂起的 REPLACE 本身就会构建单页窗口（错误态则由用户重试时按新模式加载），
       * 这里只记录已生效模式，不重复发请求覆盖在途加载。
       */
      logger.info(
        'paging-mode defer tid=%{public}s navMode=%{public}s swipe=%{public}s loading=%{public}s total=%{public}d',
        this.threadTid, navMode, String(canSwipe), String(this.isLoading), this.mgr.totalPages
      )
      return
    }
    const targetPage: number = clampThreadPagingPage(this.displayPage, this.mgr.totalPages)
    logger.info(
      'paging-mode normalize tid=%{public}s navMode=%{public}s swipe=%{public}s display=%{public}d ' +
        'target=%{public}d total=%{public}d gen=%{public}d',
      this.threadTid, navMode, String(canSwipe), this.displayPage, targetPage,
      this.mgr.totalPages, this.mgr.getGeneration()
    )
    this.loadPosts(targetPage, ThreadLoadMode.REPLACE)
  }

  /** 预加载和手势共用在途请求。换帖、筛选或刷新后不再接收旧响应。 */
  private async preparePane(page: number, foreground: boolean): Promise<ThreadPane | undefined> {
    const existing = this.paneAt(page)
    if (existing) return existing
    /* 防重：窗口已加载页不得再创建同页 pane（滑页模式应是一页一 List） */
    if (this.mgr.isPageLoaded(page)) return undefined
    let request = this.pageRequests.get(page)
    if (!request) {
      request = this.fetchPostsPage(page, '', foreground ? 15000 : 10000,
        foreground ? taskpool.Priority.HIGH : taskpool.Priority.LOW, this.mgr.posts)
      this.pageRequests.set(page, request)
    }
    try {
      const result = await request
      const ready = this.paneAt(page)
      if (ready) return ready
      if (!this.canSwipePage() || this.pageRequests.get(page) !== request || !this.listMounted ||
        Math.abs(page - this.displayPage) !== 1 || !result.ok || result.pagination.page !== page ||
        this.mgr.isPageLoaded(page)) return undefined
      const pane = new ThreadPane(++this.paneSequence, page, result)
      this.markPendingRestore(pane)
      this.panes = this.panes.concat([pane])
      return pane
    } catch (error) {
      return undefined
    } finally {
      if (this.pageRequests.get(page) === request) this.pageRequests.delete(page)
    }
  }

  /** 为新创建的 pane 标记历史锚点恢复：首次挂载时无论是否为活动页都执行。 */
  private markPendingRestore(pane: ThreadPane): void {
    const anchor: FloorPosition | undefined = this.pagePositions.get(pane.page)
    if (anchor === undefined) return
    pane.pendingRestore = true
    pane.restoreScrollIssued = false
    pane.restoreScrollObserved = false
    pane.space = anchor.space
  }

  private warmSwipePages(page: number, generation: number): void {
    if (generation !== this.mgr.getGeneration() || !this.listMounted || this.refreshingReplies ||
      !this.canSwipePage()) return
    for (const next of [page + 1, page - 1]) {
      /* 防重：不预加载窗口已加载页，也不为已有同页 pane 重复发请求 */
      if (next > 0 && next <= this.mgr.totalPages && !this.mgr.isPageLoaded(next) && !this.paneAt(next)) {
        this.preparePane(next, false)
      }
    }
  }

  /**
   * 恢复 pane 的历史锚点与短尾补白。
   *
   * 新创建的 pane 可能在同批状态里直接成为活动页（快速滑动时 `preparePane` 返回后
   * 立刻 `swipePage`），`onAppear` 的 active 分支曾跳过恢复，导致 1→2→3→2→1
   * 回退时丢失页内位置。恢复职责不再看 active，而由首次挂载时的 `pendingRestore` 驱动；
   * 恢复完成前不更新 lastScroll*，也不允许进度记录覆盖旧锚点。
   */
  private restorePaneAnchor(pane: ThreadPane): void {
    if (!pane.pendingRestore || pane.restoreScheduled) return
    const anchor: FloorPosition | undefined = this.pagePositions.get(pane.page)
    if (anchor === undefined) {
      pane.pendingRestore = false
      pane.restoreScrollIssued = false
      pane.restoreScrollObserved = false
      return
    }
    const index: number = pane.result.posts.findIndex((post: PostInfo): boolean => post.pid === anchor.pid)
    if (index < 0) {
      pane.pendingRestore = false
      pane.restoreScrollIssued = false
      pane.restoreScrollObserved = false
      pane.space = 0
      pane.start = 0
      pane.center = 0
      pane.end = 0
      if (pane.id === this.activeId) {
        /*
         * 锚点楼层已不在新 pane（被删除 / 被过滤 / 服务端改版）：不能沿用旧页的可见索引
         * 与短尾补白，按新页页首重置当前页状态，再恢复边缘协调与进度记录。
         */
        this.lastScrollStart = 0
        this.lastScrollCenter = 0
        this.lastScrollEnd = 0
        this.displayPage = pane.page
        if (this.resumeSpace !== 0) this.resumeSpace = 0
        this.scheduleProgressRecord()
        this.scheduleReconcile(this.mgr.getGeneration())
      }
      return
    }
    const restoreToken: number = this.paneRestoreToken
    pane.restoreScheduled = true
    setTimeout((): void => {
      pane.restoreScheduled = false
      if (!this.isPaneRestoreAlive(pane, restoreToken)) return
      const offset = new LengthMetrics(NAV_BAR_H + this.statusBarHeight - anchor.offset)
      pane.restoreScrollIssued = true
      pane.scroller.scrollToIndex(index, false, ScrollAlign.START, { extraOffset: offset })
      setTimeout((): void => {
        if (!this.isPaneRestoreAlive(pane, restoreToken)) return
        pane.pendingRestore = false
        pane.restoreScrollIssued = false
        if (pane.restoreScrollObserved) {
          if (pane.id === this.activeId) {
            this.lastScrollStart = pane.start
            this.lastScrollCenter = pane.center
            this.lastScrollEnd = pane.end
          }
        } else {
          pane.start = index
          pane.center = index
          pane.end = index
          if (pane.id === this.activeId) {
            this.lastScrollStart = index
            this.lastScrollCenter = index
            this.lastScrollEnd = index
          }
        }
        if (pane.id === this.activeId) {
          this.displayPage = pane.page
          /* 恢复出锚点 index 后才允许记录进度，避免默认 start=0 被写回。 */
          this.scheduleProgressRecord()
          this.scheduleReconcile(this.mgr.getGeneration())
        }
        pane.restoreScrollObserved = false
        logger.info(
          'pane-anchor restore tid=%{public}s page=%{public}d pid=%{public}d index=%{public}d space=%{public}d',
          this.threadTid, pane.page, anchor.pid, index, anchor.space)
      }, 20)
    }, 0)
  }

  /**
   * 锚点恢复定时器是否仍属于当前页面会话。
   *
   * @param pane - 正在恢复的 pane
   * @param token - 排程时捕获的 `paneRestoreToken`
   * @returns 代际一致且 pane 仍挂载、仍有待恢复事务时为 true
   */
  private isPaneRestoreAlive(pane: ThreadPane, token: number): boolean {
    return token === this.paneRestoreToken && pane.mounted && pane.pendingRestore
  }

  private async swipePage(direction: number, generation: number): Promise<void> {
    const page = this.displayPage + direction
    const next = this.paneAt(page) ?? await this.preparePane(page, true)
    if (generation !== this.mgr.getGeneration()) return
    if (!next || !this.listMounted || this.listNavigationPending || this.refreshingReplies) {
      this.settling = false
      this.finishSlide(true)
      if (!next && this.listMounted) appStore.showToast('翻页失败，请重试')
      return
    }
    const current = this.panes.find((item: ThreadPane): boolean => item.id === this.activeId)
    if (current) {
      current.start = this.lastScrollStart
      current.center = this.lastScrollCenter
      current.end = this.lastScrollEnd
      current.space = this.resumeSpace
      current.blur = this.titleScrollEffectProgress
      current.result.posts = this.mgr.posts
      current.pages = this.mgr.pageOfIndex
      const index = Math.min(this.lastScrollStart, this.mgr.posts.length - 1)
      if (index >= 0) {
        try {
          this.pagePositions.set(this.displayPage, {
            pid: this.mgr.posts[index].pid, offset: this.scroller.getItemRect(index).y,
            space: this.resumeSpace
          })
        } catch (error) {
          this.pagePositions.delete(this.displayPage)
        }
      }
    }
    dismissContentSelections()
    const total = Math.max(this.mgr.totalPages, next.result.pagination.totalPages)
    const newGeneration = this.mgr.nextGeneration()
    this.mgr.replaceWith(next.result.posts, page, total)
    if (next.pages.length > 0 && next.pages.length === next.result.posts.length) {
      this.mgr.pageOfIndex = next.pages
      this.mgr.loadedPageStart = next.pages[0]
      this.mgr.loadedPageEnd = next.pages[next.pages.length - 1]
      this.mgr.updatePageCount(total)
    }
    this.postsDataSource = next.source
    this.scroller = next.scroller
    if (!next.pendingRestore) {
      this.lastScrollStart = next.start
      this.lastScrollCenter = next.center
      this.lastScrollEnd = next.end
    }
    this.resumeSpace = next.space
    this.titleScrollEffectProgress = next.blur
    this.lastReplacePage = page
    this.activeId = next.id
    this.displayPage = page
    this.slideX = 0
    this.settling = false
    this.panes = this.panes.filter((item: ThreadPane): boolean => Math.abs(item.page - page) <= 1)
    this.applyPageInfo(next.result)
    this.recordPageOpen(next.result)
    if (!next.pendingRestore) {
      this.scheduleProgressRecord()
    }
    setTimeout((): void => this.warmSwipePages(page, newGeneration), 80)
  }

  private updateSlide(event: GestureEvent): void {
    if (this.drag.vertical || this.drag.cancelled || this.settling || !this.listWidth ||
      this.slideGeneration !== this.mgr.getGeneration() ||
      this.isLoading || this.refreshingReplies || this.listNavigationPending || this.singlePostFallback ||
      this.isActivePaneRestoring() || !this.canSwipePage()) return
    const dx = event.offsetX
    if (!this.slideX && !isHorizontalSwipeDrag(dx, event.offsetY)) return
    const next = this.displayPage - Math.sign(dx)
    const edge = next < 1 || next > this.mgr.totalPages
    if (!edge && dx && !this.slideX && !this.paneAt(next)) this.preparePane(next, true)
    this.slideX = Math.sign(dx) * Math.min(this.listWidth, edge ? Math.abs(dx) * 0.15 : Math.abs(dx))
  }

  private finishSlide(cancel: boolean): void {
    if (this.settling) return
    if (!this.slideX) return
    const direction = -Math.sign(this.slideX)
    const page = this.displayPage + direction
    const generation = this.slideGeneration
    const commit = this.canSwipePage() && !cancel && !this.drag.cancelled && generation === this.mgr.getGeneration() &&
      Math.abs(this.slideX) >= Math.max(30, Math.min(58, this.listWidth * 0.12)) &&
      page >= 1 && page <= this.mgr.totalPages
    this.settling = true
    this.getUIContext().animateTo({
      curve: curves.interpolatingSpring(0, 1, 625, 50),
      onFinish: (): void => {
        if (generation !== this.mgr.getGeneration()) return
        if (commit) {
          this.swipePage(direction, generation)
        } else {
          this.settling = false
          this.slideX = 0
        }
      }
    }, (): void => { this.slideX = commit ? -direction * this.listWidth : 0 })
  }

  /**
   * 主动刷新（顶部下拉 / 底部下拉 / 刷新按钮共用）。
   *
   * 刷新范围由 {@link resolveRefreshPlan} 解析：
   * - 顶部下拉刷新窗口起始页（原地内容，保留滚动位置，不跳末尾）；
   * - 末页刷新（底部下拉 / 末页按钮）：无缝模式按服务端新增页继续逐页合并进连续窗口，
   *   滑页与传统翻页模式只原地更新当前 pane 页并同步 totalPages，后续新页交给独立 pane
   *   的 warm/prepare；
   * - 非末页按钮刷新当前可见页，内容真正合并进数据源而不是只同步页数后丢弃。
   *
   * 所有提交前同时校验刷新 token 与分页代际；finally 仅在 token 仍为当前会话时清理状态，
   * 旧请求不得清掉新会话的 refreshingReplies/busyEdge。
   *
   * @param plan - 刷新计划
   * @param token - 本次刷新 token
   */
  private async refreshReplies(plan: ThreadRefreshPlan, token: number): Promise<void> {
    const generation: number = this.mgr.getGeneration()
    const firstPage: number = plan.page
    let lastPage: number = firstPage
    let addedCount: number = 0
    const previousTotal: number = this.mgr.totalPages
    const previousWindowEnd: number = this.mgr.loadedPageEnd
    const affectedPosts: PostInfo[] = []
    this.panes = this.panes.filter((pane: ThreadPane): boolean => pane.id === this.activeId)
    this.pageRequests.clear()
    this.refreshingReplies = true
    try {
      for (let page: number = firstPage; page <= lastPage; page++) {
        const result: ThreadResult = await this.fetchPostsPage(
          page, '', 15000, taskpool.Priority.HIGH, this.mgr.posts.slice())
        if (!this.listMounted || token !== this.refreshToken || generation !== this.mgr.getGeneration()) return
        if (!result.ok || (result.pagination.page > 0 && result.pagination.page !== page)) {
          appStore.showToast('刷新失败，请重试')
          return
        }
        if (page === firstPage && plan.extendTail) {
          lastPage = Math.max(page, result.pagination.totalPages)
        }
        const mergeResult: MergePageResult = this.mgr.mergePage(
          result.posts, page, result.pagination.totalPages, undefined, this.currentEditGuard())
        this.applyEditMergeOutcome(mergeResult)
        this.collectMergedPosts(mergeResult, affectedPosts)
        for (let i: number = 0; i < mergeResult.updatedIndices.length; i++) {
          const index: number = mergeResult.updatedIndices[i]
          this.postsDataSource.updateAt(index, this.mgr.posts[index])
        }
        if (mergeResult.appendedPosts.length > 0) {
          this.postsDataSource.appendAll(mergeResult.appendedPosts)
          addedCount += mergeResult.appendedPosts.length
        }
        if (mergeResult.appendedPosts.length > 0 || this.mgr.loadedPageEnd !== previousWindowEnd) {
          this.clearResumeSpaceOnContentChange()
        }
      }
      if (token !== this.refreshToken || generation !== this.mgr.getGeneration()) return
      this.reconcileVoteSnapshots(affectedPosts)
      this.syncActivePaneWindow()
      this.showRefreshResultToast(plan, addedCount, this.mgr.totalPages !== previousTotal)
    } catch (error) {
      if (token === this.refreshToken && generation === this.mgr.getGeneration()) {
        appStore.showToast('刷新失败，请重试')
      }
    } finally {
      if (token === this.refreshToken) {
        this.refreshingReplies = false
        this.warmSwipePages(this.displayPage, generation)
        this.scheduleReconcile(this.mgr.getGeneration())
      }
    }
  }

  /**
   * 刷新完成后的结果提示。
   *
   * @param plan - 刷新计划
   * @param addedCount - 合并进窗口的新增帖子数
   * @param pageCountChanged - 服务端总页数是否变化
   */
  private showRefreshResultToast(plan: ThreadRefreshPlan, addedCount: number,
    pageCountChanged: boolean): void {
    if (addedCount > 0) {
      appStore.showToast('新增 ' + addedCount + ' 条回复')
      return
    }
    if (plan.extendTail) {
      appStore.showToast(pageCountChanged ? '共 ' + this.mgr.totalPages + ' 页' : '暂无新回复')
      return
    }
    if (pageCountChanged) {
      appStore.showToast('已刷新 · 共 ' + this.mgr.totalPages + ' 页')
      return
    }
    appStore.showToast('已刷新')
  }

  /**
   * 请求并完成一页帖子的通用预处理。
   *
   * @param targetPage - 请求页码
   * @param requestPid - 需要服务端定位的楼层 pid
   * @param timeoutMs - 请求超时时间
   * @param priority - BBCode 预热优先级
   * @param previousPosts - 替换前的帖子，用于补全跨页引用
   * @returns 页面接口结果
   */
  private async fetchPostsPage(
    targetPage: number,
    requestPid: string,
    timeoutMs: number,
    priority: taskpool.Priority,
    previousPosts?: PostInfo[]
  ): Promise<ThreadResult> {
    const noteMap: Record<string, string> = appStore.settingsStore.getNoteMap()
    // 「只看楼主」的取数参数跟随官方新版文章页（ArticleDetailViewModel.onAuthor →
    // ArticleRepository.getArticle）：
    //   · 普通主题：authorid = 楼主 uid，opt 不传；
    //   · 匿名主题：authorid = "-1"（官方 CurrentTopic.isAnonymity() 的哨兵值），
    //     opt = "512"，由服务端按 authorid 过滤。
    // 匿名帖的楼层 uid 是页内局部号（逐页重排），只有主题作者 id 恒为 -1，所以服务端
    // 过滤必须用哨兵值；客户端不再用局部号拼参数。
    const anonymousTopicAuthor: boolean = this.authorOnly && this.isAnonymousTopicAuthor()
    // '0' 是解析器给「作者 id 未知」的占位值（不是真实 uid），不能作为过滤参数发出去。
    const knownAuthorId: string = this.threadAuthorId !== '0' ? this.threadAuthorId : ''
    const serverAuthorId: string = this.authorOnly
      ? (anonymousTopicAuthor ? ANONYMOUS_TOPIC_AUTHOR_ID : knownAuthorId)
      : ''
    const serverAuthorOpt: string = anonymousTopicAuthor ? ONLY_AUTHOR_OPT : ''
    // 官方不做客户端二次过滤；这里保留一层 authorKey 兜底（服务端若忽略过滤参数，
    // 至少仍按楼主身份筛一遍）。服务端过滤生效时该兜底不改变结果；稳定键未知时
    // 不过滤（宁可多显示，也不给空列表）。
    const canFilterLocally: boolean = this.authorOnly && this.hasThreadAuthorKey
    // 来源分流：保存的帖子离线存档从本地同形状 JSON 读取并解释，与在线走同一条渲染管线；
    // 其余来源保持服务器请求模式。
    const result: ThreadResult = this.threadSource === ThreadSource.SAVED
      ? await withTimeout<ThreadResult>(getSavedThreadResult(
        this.threadTid, targetPage,
        appStore.settingsStore.getBlacklistIds(), appStore.settingsStore.getEnabledKeywords(),
        noteMap,
        // 离线存档用 `authorKey` 而不是 uid 过滤：匿名存档里 uid 也是页内局部号，
        // 拿它筛只会得到空结果。没有可用稳定键时传空串 → 不筛（返回全部），
        // 避免"只看楼主"在键未知时给出一张空列表。
        this.authorOnly && this.hasThreadAuthorKey ? this.threadAuthorKey : ''
      ), timeoutMs)
      : await withTimeout<ThreadResult>(getThread(
        appStore.auth.token, this.threadTid, requestPid,
        serverAuthorId, String(targetPage),
        appStore.settingsStore.getBlacklistIds(), appStore.settingsStore.getEnabledKeywords(),
        noteMap, undefined, serverAuthorOpt
      ), timeoutMs)
    if (!result.ok) {
      return result
    }
    applyBlacklistStateToPosts(result.posts, appStore.settingsStore.getBlacklistIds())
    if (canFilterLocally) {
      result.posts = result.posts.filter((post: PostInfo): boolean =>
        isTopicAuthorPost(this.hasThreadAuthorKey, this.threadAuthorKey, post))
    }
    try {
      await preWarmPosts(result.posts, false, priority)
    } catch (error) {
      logger.warn('preWarmPosts failed: %{public}s', formatError(error))
    }
    this.processPostsQuoteInjection(result.posts, previousPosts)
    return result
  }

  /**
   * 取一页帖子；单帖兜底命中已删除楼层时回退到整页视图。
   *
   * 官方 read.php 对已删除 / 不可见楼层的单帖请求（带 pid）返回的是 0 楼层的空
   * 帖子页，取数层已将其归一为 {@link THREAD_FLOOR_MISSING_ERROR}。若仍停在错误页，
   * 用户既进不去帖子、也看不到主题内容，且错误文案与"楼层没了"无关。这里改为
   * 回退第 1 页整页视图，成功后提交分支提示一次「该楼层不存在或已删除」。
   *
   * 其余失败（网络 / 权限 / 帖子锁定等）保持原错误态，不误报为楼层删除。
   * 回退结果以返回值携带（而非组件字段），跨 await 的切页 / 切帖不会污染新一轮加载。
   *
   * @param targetPage - 请求页码
   * @param requestPid - 请求 pid（仅单帖兜底时非空）
   * @param previousPosts - 替换前的帖子，用于跨页引用补全
   * @param generation - 本次替换加载的分页会话代际
   * @returns 取数结果与是否发生了楼层已删除的回退
   */
  private async fetchPageWithFloorFallback(targetPage: number, requestPid: string,
    previousPosts: PostInfo[], generation: number): Promise<ThreadPageFetch> {
    let result: ThreadResult = new ThreadResult()
    try {
      result = await this.fetchPostsPage(
        targetPage, requestPid, 15000, taskpool.Priority.HIGH, previousPosts)
    } catch (error) {
      // 兜底请求异常（超时等）时复位兜底标记：错误页重试改为整页请求，不再重复单帖兜底。
      // ArkTS 的 throw 只接受 Error，这里按项目统一口径用 formatError 还原消息后重抛。
      this.singlePostFallback = false
      this.fallbackPrevTotalPages = 0
      this.fallbackPrevPage = 0
      throw new Error(formatError(error))
    }
    if (result.ok || !this.singlePostFallback
      || result.error !== THREAD_FLOOR_MISSING_ERROR) {
      return new ThreadPageFetch(result, false)
    }
    if (generation !== this.mgr.getGeneration()) {
      // 已有新一轮加载接管：不再回退（结果会被调用方的代际校验丢弃）
      return new ThreadPageFetch(result, false)
    }
    return await this.reopenFullPageAfterMissingFloor(previousPosts, result.error, generation)
  }

  /**
   * 单帖兜底命中已删除楼层后，回退到第 1 页整页视图。
   *
   * 回退前清空定位意图：整页视图已确认不含目标 pid，若保留 pendingTargetPid，
   * `applyListNavigation` 会再次发起单帖兜底，形成"兜底 → 回退 → 再兜底"循环。
   * 使用较短超时（10s）：单帖请求已等过一轮，回退只为让用户进入帖子，不再叠加 15s。
   *
   * @param previousPosts - 替换前的帖子，用于跨页引用补全
   * @param reason - 单帖兜底的失败原因（仅用于日志）
   * @param generation - 本次替换加载的分页会话代际
   * @returns 整页取数结果与楼层已删除标记（仅整页成功且代际未变时为 true）
   */
  private async reopenFullPageAfterMissingFloor(previousPosts: PostInfo[],
    reason: string, generation: number): Promise<ThreadPageFetch> {
    logger.warn(
      'floor-missing reopen tid=%{public}s pid=%{public}s error=%{public}s',
      this.threadTid, this.pendingTargetPid, reason
    )
    this.singlePostFallback = false
    this.fallbackPrevTotalPages = 0
    this.fallbackPrevPage = 0
    this.pendingTargetPid = ''
    const result: ThreadResult = await this.fetchPostsPage(
      1, '', 10000, taskpool.Priority.HIGH, previousPosts
    )
    return new ThreadPageFetch(result, result.ok && generation === this.mgr.getGeneration())
  }

  /**
   * 加载一页帖子并按替换、后置或前置模式提交到连续窗口。
   *
   * 只有替换操作会推进分页会话代际；同一会话内的前置和后置请求可以并行，
   * 且分别维护自己的 loading 状态。
   *
   * @param targetPage - 请求页码
   * @param mode - 提交模式
   */
  private async loadPosts(targetPage: number, mode: ThreadLoadMode): Promise<void> {
    if (mode === ThreadLoadMode.REPLACE) {
      this.invalidateRefresh()
      clearAllVoteSnapshots()
      this.opening++
      this.resumeSpace = 0
      this.settling = false
      this.pullProgress = 0
      this.slideX = 0
      this.clearSwipePages()
    }
    const previousPosts: PostInfo[] = mode === ThreadLoadMode.REPLACE ? this.mgr.posts.slice() : []
    const previousGeneration: number = this.mgr.getGeneration()
    const previousStart: number = this.mgr.loadedPageStart
    const previousEnd: number = this.mgr.loadedPageEnd
    if (mode === ThreadLoadMode.REPLACE) {
      if (this.listNavigationPending) {
        this.cancelListNavigation(this.listNavigationGeneration, 'superseded')
      }
      this.cancelPrependAnchor('replace')
      this.listMounted = false
      this.lastReplacePage = targetPage
      this.mgr.reset()
      this.prefetchGenerationByPage.clear()
      this.postsDataSource.clear()
      this.isLoading = true
      this.loadingContentOpacity = 0
      clearTimeout(this.loadingDelayTimer)
      this.loadingDelayTimer = setTimeout((): void => {
        if (this.isLoading) {
          this.getUIContext()?.animateTo({ duration: 150, curve: Curve.EaseInOut }, (): void => {
            this.loadingContentOpacity = 1
          })
        }
      }, 400)
      this.isLoadingMore = false
      this.isLoadingPrevious = false
      this.hasError = false
      this.lastScrollStart = 0
      this.lastScrollCenter = 0
      this.lastScrollEnd = 0
      this.titleScrollEffectProgress = 0
    } else if (mode === ThreadLoadMode.APPEND) {
      this.isLoadingMore = true
    } else {
      this.isLoadingPrevious = true
    }

    const generation: number = this.mgr.getGeneration()
    // 本次 REPLACE 的定位意图：路由进入（含引用跳转）携带目标 pid；
    // 请求参数默认不带 pid（服务端带 pid 返回单帖视图，丢失页码与楼层）。
    // 仅单帖兜底时携带 pid，由服务端返回包含目标楼的单帖数据。
    const navPid: string = mode === ThreadLoadMode.REPLACE ? this.pendingTargetPid : ''
    const requestPid: string = mode === ThreadLoadMode.REPLACE && this.singlePostFallback ? navPid : ''
    let windowAdvanced: boolean = false
    logger.info(
      'page-load start mode=%{public}s tid=%{public}s requested=%{public}d pid=%{public}s gen=%{public}d ' +
        'previousGen=%{public}d previousWindow=%{public}d-%{public}d display=%{public}d',
      this.getLoadModeName(mode), this.threadTid, targetPage, requestPid, generation,
      previousGeneration, previousStart, previousEnd, this.displayPage
    )

    try {
      // 单帖兜底命中已删除楼层时不再停在错误页：取数层把"单帖视图 0 楼层"归一为
      // 可读原因，这里据此回退整页视图，让用户至少能进入帖子（见 fetchPageWithFloorFallback）。
      const page: ThreadPageFetch = mode === ThreadLoadMode.REPLACE
        ? await this.fetchPageWithFloorFallback(targetPage, requestPid, previousPosts, generation)
        : new ThreadPageFetch(
          await this.fetchPostsPage(targetPage, requestPid, 15000, taskpool.Priority.HIGH, previousPosts), false)
      const result: ThreadResult = page.result
      if (generation !== this.mgr.getGeneration()) {
        logger.warn(
          'page-load stale mode=%{public}s tid=%{public}s requested=%{public}d capturedGen=%{public}d currentGen=%{public}d',
          this.getLoadModeName(mode), this.threadTid, targetPage, generation, this.mgr.getGeneration()
        )
        this.pendingTargetLastPost = false
        return
      }

      if (result.ok) {
        const resolvedPage: number = result.pagination.page > 0 ? result.pagination.page : targetPage
        logger.info(
          'page-load response mode=%{public}s tid=%{public}s requested=%{public}d resolved=%{public}d ' +
            'total=%{public}d posts=%{public}d gen=%{public}d',
          this.getLoadModeName(mode), this.threadTid, targetPage, resolvedPage,
          result.pagination.totalPages, result.posts.length, generation
        )
        this.applyPageInfo(result)

        if (mode === ThreadLoadMode.REPLACE) {
          if (this.pendingTargetLastPost && result.posts.length > 0) {
            // 无已知 pid 的「前往查看」：定位到服务端末页最后一个楼层（通常即刚回复的楼层）
            this.pendingTargetPid = String(result.posts[result.posts.length - 1].pid)
          }
          this.pendingTargetLastPost = false
          /* 窗口外编辑的跨页 REPLACE：在建立新窗口/pane 之前按三态保护编辑楼层。
             旧缓存时替换为克隆的乐观正文，确认/归一化时同步引用弹窗并清理快照；
             本页不含被编辑 pid 时保留快照继续等待目标页（不能在此清掉）。 */
          const replaceGuard: ReplaceEditGuardResult = applyReplaceEditGuard(result.posts, this.currentEditGuard())
          result.posts = replaceGuard.posts
          const replaceOutcome: EditGuardOutcome | null = replaceGuard.outcome
          if (replaceOutcome !== null) {
            logger.info(
              'replace-edit-guard tid=%{public}s pid=%{public}d state=%{public}d page=%{public}d gen=%{public}d',
              this.threadTid, replaceOutcome.pid, replaceOutcome.state, resolvedPage, generation
            )
          }
          this.applyEditReplaceOutcome(replaceGuard)
          this.mgr.replaceWith(result.posts, resolvedPage, result.pagination.totalPages)
          if (this.singlePostFallback && this.fallbackPrevTotalPages > 0) {
            // 单帖视图把 totalPages 重置为 1：恢复兜底前整页窗口的真实总页数，
            // 否则分页器消失且 hasNextPage 恒假，用户被困在单帖窗口无法扩展
            this.mgr.totalPages = this.fallbackPrevTotalPages
          }
          const pane = new ThreadPane(++this.paneSequence, resolvedPage, result)
          this.activeId = pane.id
          this.panes = [pane]
          this.postsDataSource = pane.source
          this.scroller = pane.scroller
          this.displayPage = resolvedPage
          this.recordPageOpen(result)
          this.prepareListNavigation(generation, resolvedPage, this.pendingTargetPid)
          if (page.floorMissing) {
            // 本次是"目标楼层已删除"回退后的整页视图：楼层不可能出现，明确告知用户
            appStore.showToast(THREAD_FLOOR_MISSING_ERROR)
          }
          // 首屏内容落屏后再引导（一次性的新功能提示，内部自带「已提示」判定）
          this.maybeShowTreeReadingGuide()
        } else if (mode === ThreadLoadMode.APPEND) {
          const previousEnd: number = this.mgr.loadedPageEnd
          const added: PostInfo[] = this.mgr.appendPosts(
            result.posts, resolvedPage, result.pagination.totalPages
          )
          windowAdvanced = this.mgr.loadedPageEnd !== previousEnd
          if (added.length > 0) {
            this.postsDataSource.appendAll(added)
          }
          if (added.length > 0 || windowAdvanced) {
            this.clearResumeSpaceOnContentChange()
          }
        } else {
          const previousStart: number = this.mgr.loadedPageStart
          const anchorPrepared: boolean = this.preparePrependAnchor(resolvedPage)
          const added: PostInfo[] = this.mgr.prependPosts(
            result.posts, resolvedPage, result.pagination.totalPages
          )
          windowAdvanced = this.mgr.loadedPageStart !== previousStart
          if (added.length > 0) {
            this.postsDataSource.prependAll(added)
            if (anchorPrepared) {
              this.schedulePrependAnchorRestore()
            }
          } else if (anchorPrepared) {
            this.cancelPrependAnchor('no-inserted-posts')
          }
          if (added.length > 0 || windowAdvanced) {
            this.clearResumeSpaceOnContentChange()
          }
        }
        logger.info(
          'page-load commit mode=%{public}s tid=%{public}s requested=%{public}d resolved=%{public}d ' +
            'gen=%{public}d window=%{public}d-%{public}d posts=%{public}d advanced=%{public}s',
          this.getLoadModeName(mode), this.threadTid, targetPage, resolvedPage, generation,
          this.mgr.loadedPageStart, this.mgr.loadedPageEnd, this.mgr.posts.length, String(windowAdvanced)
        )
        this.triggerPrefetches()
      } else {
        logger.error(
          'page-load response-error mode=%{public}s tid=%{public}s requested=%{public}d gen=%{public}d error=%{public}s',
          this.getLoadModeName(mode), this.threadTid, targetPage, generation, result.error || '加载失败'
        )
        if (mode === ThreadLoadMode.REPLACE) {
          this.pendingTargetLastPost = false
          this.hasError = true
          this.errorMsg = result.error || '加载失败'
          this.postsDataSource.clear()
          this.cancelListNavigation(generation, 'response-error')
        }
      }
    } catch (error) {
      if (generation !== this.mgr.getGeneration()) {
        logger.warn(
          'page-load exception stale mode=%{public}s tid=%{public}s requested=%{public}d ' +
            'capturedGen=%{public}d currentGen=%{public}d error=%{public}s',
          this.getLoadModeName(mode), this.threadTid, targetPage, generation,
          this.mgr.getGeneration(), formatError(error)
        )
        this.pendingTargetLastPost = false
        return
      }
      if (mode === ThreadLoadMode.REPLACE) {
        this.pendingTargetLastPost = false
        this.hasError = true
        this.errorMsg = formatError(error) || '加载失败'
        this.postsDataSource.clear()
        this.cancelListNavigation(generation, 'exception')
      } else {
        logger.error('loadPosts failed: %{public}s', formatError(error))
      }
    } finally {
      if (generation !== this.mgr.getGeneration()) return
      if (mode === ThreadLoadMode.REPLACE) {
        clearTimeout(this.loadingDelayTimer)
        this.loadingDelayTimer = -1
        this.loadingContentOpacity = 0
        this.isLoading = false
        this.scheduleListNavigation()
      } else if (mode === ThreadLoadMode.APPEND) {
        this.isLoadingMore = false
      } else {
        this.isLoadingPrevious = false
      }
      if (windowAdvanced) {
        this.scheduleReconcile(generation)
      }
      logger.info(
        'page-load end mode=%{public}s tid=%{public}s requested=%{public}d gen=%{public}d ' +
          'window=%{public}d-%{public}d loading=%{public}s navPending=%{public}s error=%{public}s',
        this.getLoadModeName(mode), this.threadTid, targetPage, generation,
        this.mgr.loadedPageStart, this.mgr.loadedPageEnd, String(this.isLoading),
        String(this.listNavigationPending), String(this.hasError)
      )
    }
  }

  /**
   * 为快速回复和被截断的引用补全原楼层内容。
   *
   * 纯逻辑已下沉至 {@link injectQuoteContent}，本方法仅转发当前窗口数据。
   *
   * @param posts - 需要处理的页面帖子
   * @param prevPosts - 替换前的帖子，用于查找跨页引用
   */
  private processPostsQuoteInjection(posts: PostInfo[], prevPosts?: PostInfo[]): void {
    injectQuoteContent(posts, this.mgr.posts, prevPosts)
  }

  /**
   * 启动当前连续窗口两侧的按页预取。
   */
  private triggerPrefetches(): void {
    if (appStore.settings.threadNavMode === ThreadNavMode.PAGE) return
    if (appStore.settings.prefetchPageCount <= 0) return
    this.prefetchAroundWindow()
  }

  /**
   * 并行预取连续窗口两侧的页面。
   *
   * 预取可以乱序完成，但结果只进入按页缓存；可见列表只能由紧邻窗口边界的页面扩展，
   * 因而不会出现前向或后向缺页。
   */
  private async prefetchAroundWindow(): Promise<void> {
    const generation: number = this.mgr.getGeneration()
    const prefetchCount: number = appStore.settings.prefetchPageCount
    const firstPage: number = Math.max(this.mgr.loadedPageStart - prefetchCount, 1)
    const lastPage: number = Math.min(this.mgr.loadedPageEnd + prefetchCount, this.mgr.totalPages)
    const pagesToFetch: number[] = []
    for (let page: number = firstPage; page <= lastPage; page++) {
      const inFlightGeneration: number | undefined = this.prefetchGenerationByPage.get(page)
      if (this.mgr.isPageLoaded(page) || this.mgr.hasPrefetchedPage(page) || inFlightGeneration === generation) {
        continue
      }
      this.prefetchGenerationByPage.set(page, generation)
      pagesToFetch.push(page)
    }
    if (pagesToFetch.length === 0) return
    if (logger.isVerbose()) {
      logger.verbose(
        'prefetch start tid=%{public}s gen=%{public}d window=%{public}d-%{public}d range=%{public}d-%{public}d count=%{public}d',
        this.threadTid, generation, this.mgr.loadedPageStart, this.mgr.loadedPageEnd,
        firstPage, lastPage, pagesToFetch.length
      )
    }

    try {
      const requests: Promise<FetchPageResult | null>[] = []
      for (let i: number = 0; i < pagesToFetch.length; i++) {
        const page: number = pagesToFetch[i]
        requests.push(this.fetchPostsPage(page, '', 10000, taskpool.Priority.MEDIUM)
          .then((result: ThreadResult): FetchPageResult => {
            const pageResult: FetchPageResult = new FetchPageResult()
            pageResult.page = page
            pageResult.result = result
            return pageResult
          })
          .catch((): null => null))
      }
      const results: (FetchPageResult | null)[] = await Promise.all(requests)
      if (generation !== this.mgr.getGeneration()) return
      for (let i: number = 0; i < results.length; i++) {
        const pageResult: FetchPageResult | null = results[i]
        if (pageResult === null || pageResult.result === null || !pageResult.result.ok) {
          continue
        }
        const resolvedPage: number = pageResult.result.pagination.page > 0
          ? pageResult.result.pagination.page
          : pageResult.page
        if (!this.mgr.isPageLoaded(resolvedPage)) {
          this.mgr.setPrefetchedPage(
            resolvedPage,
            pageResult.result.posts,
            pageResult.result.pagination.totalPages
          )
        }
      }
    } finally {
      for (let i: number = 0; i < pagesToFetch.length; i++) {
        const page: number = pagesToFetch[i]
        if (this.prefetchGenerationByPage.get(page) === generation) {
          this.prefetchGenerationByPage.delete(page)
        }
      }
      if (generation === this.mgr.getGeneration()) {
        if (logger.isVerbose()) {
          logger.verbose(
            'prefetch end tid=%{public}s gen=%{public}d window=%{public}d-%{public}d',
            this.threadTid, generation, this.mgr.loadedPageStart, this.mgr.loadedPageEnd
          )
        }
        this.reconcile()
      }
    }
  }

  /**
   * 在接近窗口末尾时提交或请求紧邻的下一页。
   */
  private tryLoadNext(): void {
    if (appStore.settings.threadNavMode === ThreadNavMode.PAGE) return
    if (this.isLoadingMore || !this.mgr.hasNextPage()) return
    const generation: number = this.mgr.getGeneration()
    const nextPage: number = this.mgr.getNextPage()
    logger.info(
      'page-edge next tid=%{public}s page=%{public}d source=%{public}s gen=%{public}d ' +
        'window=%{public}d-%{public}d visible=%{public}d-%{public}d',
      this.threadTid, nextPage, this.mgr.hasPrefetchedPage(nextPage) ? 'cache' : 'network',
      generation, this.mgr.loadedPageStart, this.mgr.loadedPageEnd,
      this.lastScrollStart, this.lastScrollEnd
    )
    if (this.mgr.hasPrefetchedPage(nextPage)) {
      this.isLoadingMore = true
      const previousEnd: number = this.mgr.loadedPageEnd
      const added: PostInfo[] = this.mgr.commitPrefetchedNextPage()
      if (added.length > 0) {
        this.postsDataSource.appendAll(added)
      }
      this.isLoadingMore = false
      if (added.length > 0 || this.mgr.loadedPageEnd !== previousEnd) {
        this.clearResumeSpaceOnContentChange()
      }
      this.triggerPrefetches()
      if (this.mgr.loadedPageEnd !== previousEnd) {
        this.scheduleReconcile(generation)
      }
      return
    }
    this.loadPosts(nextPage, ThreadLoadMode.APPEND)
  }

  /**
   * 在接近窗口开头时提交或请求紧邻的上一页。
   *
   * 视口锚点完全交给 List.maintainVisibleContentPosition，避免额外滚动造成二次位移。
   */
  private tryLoadPrev(): void {
    if (appStore.settings.threadNavMode === ThreadNavMode.PAGE) return
    if (this.isLoadingPrevious || !this.mgr.hasPreviousPage()) return
    const generation: number = this.mgr.getGeneration()
    const previousPage: number = this.mgr.getPreviousPage()
    logger.info(
      'page-edge previous tid=%{public}s page=%{public}d source=%{public}s gen=%{public}d ' +
        'window=%{public}d-%{public}d visible=%{public}d-%{public}d',
      this.threadTid, previousPage, this.mgr.hasPrefetchedPage(previousPage) ? 'cache' : 'network',
      generation, this.mgr.loadedPageStart, this.mgr.loadedPageEnd,
      this.lastScrollStart, this.lastScrollEnd
    )
    if (this.mgr.hasPrefetchedPage(previousPage)) {
      this.isLoadingPrevious = true
      const previousStart: number = this.mgr.loadedPageStart
      const anchorPrepared: boolean = this.preparePrependAnchor(previousPage)
      const added: PostInfo[] = this.mgr.commitPrefetchedPreviousPage()
      if (added.length > 0) {
        this.postsDataSource.prependAll(added)
        if (anchorPrepared) {
          this.schedulePrependAnchorRestore()
        }
      } else if (anchorPrepared) {
        this.cancelPrependAnchor('no-inserted-posts')
      }
      this.isLoadingPrevious = false
      if (added.length > 0 || this.mgr.loadedPageStart !== previousStart) {
        this.clearResumeSpaceOnContentChange()
      }
      this.triggerPrefetches()
      if (this.mgr.loadedPageStart !== previousStart) {
        this.scheduleReconcile(generation)
      }
      return
    }
    this.loadPosts(previousPage, ThreadLoadMode.PREPEND)
  }

  /**
   * 发送回复/贴条。
   *
   * 发送失败时抛出错误，使编辑器保留内容与草稿（与发新主题流程一致）；
   * 成功才由编辑器清除草稿并关闭。发送成功后不重建窗口、不发生位移，
   * 仅静默合并服务端最新数据；Toast 提供「前往查看」定位到新楼层。
   */
  private async handleReplySend(text: string, isAnony: boolean): Promise<void> {
    let result: PostReplyResult
    try {
      result = await replyManager.send(text, isAnony)
    } catch (e) {
      appStore.showToast((e as Error).message || '操作失败')
      throw new Error((e as Error).message || '操作失败')
    }
    if (!result.ok) {
      appStore.showToast(result.error || '操作失败')
      throw new Error(result.error || '操作失败')
    }
    const isComment: boolean = replyManager.type === ReplyType.COMMENT
    const targetPost: PostInfo | null = replyManager.targetPost
    // 定位目标：贴条定位到被贴楼层（postComment 响应不返回新 pid），回复定位到新楼层
    const navPid: string = isComment ? String(targetPost?.pid ?? '') : result.pid
    /* 每次新回复都从干净的「前往查看」兜底链开始：清掉上一次回复记录的 pid，
       避免本次静默刷新未追加（例如滑页模式新回复落在后续新页）时误用旧楼层。 */
    this.lastRepliedPid = ''
    if ((navPid.length > 0 && navPid !== '0') || !isComment) {
      // 回复（非贴条）即使响应未携带 pid，「前往查看」也能经静默刷新结果兜底定位
      appStore.showToastAction(isComment ? '贴条成功' : '回复成功', '前往查看', () => {
        this.goToRepliedPost(navPid)
      })
    } else {
      // 贴条且目标楼层 pid 缺失（异常）：仅提示成功，不显示无效的「前往查看」
      appStore.showToast(isComment ? '贴条成功' : '回复成功')
    }
    // 静默刷新失败仅记录，不阻断编辑器关闭
    this.silentRefreshAfterPost(replyManager.type, String(targetPost?.pid ?? ''))
  }

  /**
   * 发送编辑修改。
   *
   * 发送失败时抛出错误，使编辑器保留内容与草稿（与发新主题流程一致）；
   * 成功才由编辑器清除草稿并关闭。发送成功后静默合并被编辑楼层所在页，
   * 不发生位移；Toast 提供「前往查看」定位到被编辑楼层。
   */
  private async handleEditSend(text: string, isAnony: boolean): Promise<void> {
    let result: PostReplyResult
    try {
      result = await replyManager.send(text, isAnony)
    } catch (e) {
      appStore.showToast((e as Error).message || '编辑失败')
      throw new Error((e as Error).message || '编辑失败')
    }
    if (!result.ok) {
      appStore.showToast(result.error || '编辑失败')
      throw new Error(result.error || '编辑失败')
    }
    const targetPost: PostInfo | null = replyManager.targetPost
    const editPid: string = String(targetPost?.pid ?? '')
    // 记录编辑快照（须在乐观更新改写 content 之前读取旧正文）：静默刷新若返回
    // read.php 旧缓存（内容与编辑前一致）则跳过覆盖，防止新正文被回退成旧内容
    if (targetPost !== null) {
      this.lastEditSnapshot = new EditSnapshot()
      this.lastEditSnapshot.pid = targetPost.pid
      this.lastEditSnapshot.oldContent = targetPost.content
      this.lastEditSnapshot.newContent = text.replace(/\n/g, '<br/>')
    }
    if (editPid.length > 0) {
      appStore.showToastAction('编辑成功', '前往查看', () => {
        this.goToRepliedPost(editPid, true)
      })
    } else {
      // 异常情况下无定位目标：仅提示成功
      appStore.showToast('编辑成功')
    }
    // 乐观更新：编辑成功后立即用编辑正文刷新本地楼层，不等静默刷新——刚提交后
    // read.php/CDN 缓存可能未失效，静默刷新拿到的仍是旧内容，乐观更新保证用户
    // 第一时间看到新正文。换行按 NGA content 约定转 <br/>，其余 BBCode 原样保留；
    // 静默刷新结果到达后以服务端内容为准覆盖（本方法不改 pid/楼层位置）。
    // uiRev 递增使 LazyForEach 键值（pid + uiRev）变化，触发该楼层组件重建刷新。
    if (targetPost !== null) {
      const optimisticIndex: number = this.mgr.findPostIndex(targetPost.pid)
      if (optimisticIndex >= 0) {
        const optimisticPost: PostInfo = this.mgr.posts[optimisticIndex]
        optimisticPost.uiRev++
        optimisticPost.content = text.replace(/\n/g, '<br/>')
        this.postsDataSource.updateAt(optimisticIndex, optimisticPost)
      }
      // 引用弹窗保留在编辑器下方：把同一楼层的更新正文同步给仍打开的弹窗。
      targetPost.uiRev++
      targetPost.content = text.replace(/\n/g, '<br/>')
      this.quoteDialogStack.syncPost(targetPost)
    }
    // 静默刷新失败仅记录，不阻断编辑器关闭
    this.silentRefreshAfterPost(replyManager.type, editPid)
  }

  /**
   * 回复/贴条/编辑成功后的静默刷新：不重建窗口、不卸载 List、不发生位移。
   *
   * 与 REPLACE 整页重建不同，本路径在同一分页代际内把服务端最新一页合并进
   * 当前窗口（ThreadPaginationManager.mergePage），数据源只做原地更新与尾部
   * 追加，LazyForEach 的索引 key 保持稳定，滚动位置自然不动。
   *
   * 刷新范围：
   * - 回复（THREAD/FLOOR）：仅当窗口覆盖服务端末页时刷新末页；窗口停在中间页
   *   时新楼层不在窗口内、数据无变化，不发起请求。
   * - 贴条（COMMENT）/编辑（EDIT）：刷新被贴/被编辑楼层所在页（贴条挂在楼层
   *   评论里、编辑改变楼层内容，只有该页数据变化）。
   *
   * 服务端总页数增长时（新回复把末页顶到下一页），继续串行合并新末页。
   * 响应到达后校验请求代际，过期即丢弃（与 loadPosts 的 stale 检查一致）。
   * 本方法不抛异常：所有失败仅记录日志，不影响回复成功流程。
   *
   * @param type - 提交类型（决定刷新范围）
   * @param targetPostPid - 被贴条/被编辑楼层的 pid（仅 COMMENT/EDIT 使用）
   */
  private async silentRefreshAfterPost(type: ReplyType, targetPostPid: string): Promise<void> {
    // 离线存档模式：新楼层不在本地存档内，静默刷新无意义且每次多走两轮
    // 存档 REPLACE/merge（新 pid 必然未命中），直接短路。
    if (this.isSavedSource()) {
      return
    }
    let refreshPage: number = 0
    if (type === ReplyType.COMMENT || type === ReplyType.EDIT) {
      if (targetPostPid.length === 0) {
        return
      }
      const targetIndex: number = this.mgr.findPostIndex(parseInt(targetPostPid, 10))
      if (targetIndex < 0) {
        /* 目标楼层不在当前窗口：无可合并页。编辑场景（引用弹窗编辑窗口外楼层）保留
           编辑快照，待目标页经 loadPosts(REPLACE) 进入时由 applyReplaceEditGuard 保护。 */
        return
      }
      refreshPage = this.mgr.pageOfIndex[targetIndex]
    } else if (this.mgr.loadedPageEnd >= this.mgr.totalPages) {
      // 窗口覆盖服务端末页：新回复楼层落在末页（或服务端已翻到下一页）
      refreshPage = this.mgr.loadedPageEnd
    } else {
      // 窗口停在中间页：新楼层不在窗口内，数据无变化
      return
    }

    const generation: number = this.mgr.getGeneration()
    let page: number = refreshPage
    let attempts: number = 0
    const previousWindowEnd: number = this.mgr.loadedPageEnd
    const affectedPosts: PostInfo[] = []
    try {
      while (attempts < 3) {
        attempts++
        let result: ThreadResult
        try {
          result = await this.fetchPostsPage(page, '', 15000, taskpool.Priority.HIGH, this.mgr.posts.slice())
        } catch (e) {
          logger.warn('回复后静默刷新请求失败: %{public}s', formatError(e))
          return
        }
        if (generation !== this.mgr.getGeneration()) {
          logger.warn(
            '回复后静默刷新过期丢弃 gen=%{public}d current=%{public}d',
            generation, this.mgr.getGeneration()
          )
          return
        }
        if (!result.ok) {
          logger.warn('回复后静默刷新响应失败: %{public}s', result.error || '未知错误')
          return
        }
        const resolvedPage: number = result.pagination.page > 0 ? result.pagination.page : page
        // 编辑保护对所有静默刷新路径统一生效（含回复/贴条触发的合并）：只要编辑快照
        // 尚未确认，服务端返回旧缓存时保留乐观正文、归一化/确认时按实际正文同步弹窗。
        const mergeResult: MergePageResult = this.mgr.mergePage(
          result.posts, resolvedPage, result.pagination.totalPages, undefined, this.currentEditGuard()
        )
        this.applyEditMergeOutcome(mergeResult)
        this.collectMergedPosts(mergeResult, affectedPosts)
        for (let i: number = 0; i < mergeResult.updatedIndices.length; i++) {
          const idx: number = mergeResult.updatedIndices[i]
          this.postsDataSource.updateAt(idx, this.mgr.posts[idx])
        }
        if (mergeResult.appendedPosts.length > 0) {
          this.postsDataSource.appendAll(mergeResult.appendedPosts)
          // 仅回复（THREAD/FLOOR）场景记录新楼层 pid 供「前往查看」兜底：
          // 追加到窗口末尾的最后一项通常即刚回复的楼层（并发回复时可能是他人楼层，属近似）；
          // EDIT/COMMENT 刷新的是目标楼层所在页，若该页恰为末页会把他人新回复一并追加，
          // 此时不得污染 lastRepliedPid，否则后续回复的「前往查看」会定位到错误楼层。
          if (type === ReplyType.THREAD || type === ReplyType.FLOOR) {
            this.lastRepliedPid = String(mergeResult.appendedPosts[mergeResult.appendedPosts.length - 1].pid)
          }
        }
        if (mergeResult.updatedIndices.length === 0 && mergeResult.appendedPosts.length === 0) {
          // 合并无效果：请求页与服务端确认页错位（mergePage 拒绝提交，常见于 HTML 模式
          // __PAGE 解析失败回退、只看楼主页码体系差异或服务端分页漂移），或服务端返回
          // 的内容与窗口内已有内容相同（编辑刚提交后 read.php 缓存未失效）。此时 UI 不会
          // 有可见变化，warn 便于运行时定位（对照「编辑后 UI 不刷新」报告）。
          logger.warn(
            'reply-silent-merge no-op type=%{public}s requested=%{public}d resolved=%{public}d ' +
              'total=%{public}d window=%{public}d-%{public}d posts=%{public}d gen=%{public}d',
            String(type), page, resolvedPage, this.mgr.totalPages,
            this.mgr.loadedPageStart, this.mgr.loadedPageEnd, result.posts.length, generation
          )
        }
        logger.info(
          'reply-silent-merge tid=%{public}s page=%{public}d total=%{public}d updated=%{public}d ' +
            'appended=%{public}d gen=%{public}d',
          this.threadTid, resolvedPage, this.mgr.totalPages, mergeResult.updatedIndices.length,
          mergeResult.appendedPosts.length, generation
        )
        if (mergeResult.appendedPosts.length > 0 || this.mgr.loadedPageEnd !== previousWindowEnd) {
          this.clearResumeSpaceOnContentChange()
        }
        if (this.mgr.totalPages <= page) {
          break
        }
        // 贴条/编辑只刷新目标楼层所在页：合并该页后即结束，不把窗口逐页推进到
        // 服务端末页（§5.1「贴条/编辑刷新目标楼层所在页」——目标楼层位置不随新回复
        // 变化，继续请求 E+1/E+2 只会把无关楼层整页追加进窗口，造成无谓加载与位移）。
        if (type === ReplyType.COMMENT || type === ReplyType.EDIT) {
          break
        }
        /* 滑页/传统翻页模式一页一 List：不得把新增后续页追加进当前活动 pane，
           只更新 totalPages，后续新页交给独立 pane 的 warm/prepare。 */
        if (!this.isContinuousWindowMode()) {
          break
        }
        // 服务端已翻页（仅回复场景）：逐页推进到下一相邻页继续合并（mergePage 只接受
        // 窗口内页或相邻下一页，直接跳到最新总页数会跳过中间页导致新楼层漏合并）
        const nextPage: number = Math.min(this.mgr.totalPages, this.mgr.loadedPageEnd + 1)
        if (nextPage <= page) {
          // 窗口未推进但总页数增长（异常）：放弃后续页，避免死循环
          logger.warn(
            '回复后静默刷新窗口未推进 page=%{public}d total=%{public}d end=%{public}d',
            page, this.mgr.totalPages, this.mgr.loadedPageEnd
          )
          break
        }
        page = nextPage
      }
    } catch (e) {
      // 合并/数据源通知阶段的意外异常：仅记录，不影响回复成功流程与编辑器关闭
      logger.warn('回复后静默刷新合并失败: %{public}s', formatError(e))
      return
    }
    // 窗口边界可能推进，恢复边缘协调与预取
    if (generation !== this.mgr.getGeneration()) {
      return
    }
    this.reconcileVoteSnapshots(affectedPosts)
    this.syncActivePaneWindow()
    this.triggerPrefetches()
    this.scheduleReconcile(generation)
    if (this.canSwipePage()) {
      this.warmSwipePages(this.displayPage, generation)
    }
  }

  /**
   * 「前往查看」：定位到回复/贴条/编辑的目标楼层。
   *
   * 目标 pid 解析链（按序取第一个非空值）：
   * 1. 调用方传入的候选 pid（回复场景为提交响应 pid，贴条/编辑为被贴/被编辑楼层 pid）；
   * 2. 静默刷新后追加到窗口末尾的新楼层 pid（`lastRepliedPid`）；
   * 3. 仍未知（刷新未完成/失败）时，加载服务端末页并定位其最后一个楼层——
   *    新回复通常就是末页末尾，作为无 pid 信息时的最终退化。
   *
   * 窗口内命中直接页内居中滚动（零请求）；未命中（中间页回复、刷新期间窗口
   * 变化、或被只看楼主过滤）时发起一次新的整页 REPLACE 定位事务——整页请求
   * 不携带 pid（服务端带 pid 返回单帖视图，不能建立普通窗口），由
   * applyListNavigation 在页内按 pid 定位，未命中再走一次单帖兜底。
   *
   * 回调可能晚于本面板销毁触发，因此入口先校验 List 挂载状态。
   *
   * @param candidatePid - 候选目标楼层 pid（可为空，见解析链）
   * @param allowMainFloorPid - 是否允许 `'0'` 作为主楼合法 pid（编辑主楼场景；回复响应的 `'0'` 仍是异常哨兵）
   */
  private goToRepliedPost(candidatePid: string, allowMainFloorPid: boolean = false): void {
    if (this.isSavedSource()) {
      // 离线存档不含回复后的新楼层，直接提示，避免误导性的
      // 「该楼层不存在或已删除」单帖兜底
      appStore.showToast('离线存档不包含新楼层')
      return
    }
    if (!this.listMounted) {
      // 面板已销毁（Toast 是全局组件，闭包可能晚于页面生命周期触发）
      logger.warn(
        'goto-replied unmounted tid=%{public}s candidate=%{public}s last=%{public}s',
        this.threadTid, candidatePid, this.lastRepliedPid
      )
      appStore.showToast('帖子页面已关闭')
      return
    }
    let pid: string = candidatePid
    if (pid.length === 0) {
      pid = this.lastRepliedPid
    }
    // 回复响应里的 '0' 是异常哨兵值（视为无 pid）；但主楼在 HTML 通道 pid=0 是合法值，
    // 编辑主楼时若窗口内确实存在该楼则保留为目标（窗口内不存在仍退回末页兜底）。
    if (pid === '0' && (!allowMainFloorPid || this.mgr.findPostIndex(0) < 0)) {
      pid = ''
    }
    logger.info(
      'goto-replied tid=%{public}s candidate=%{public}s resolved=%{public}s gen=%{public}d ' +
        'window=%{public}d-%{public}d posts=%{public}d authorOnly=%{public}s',
      this.threadTid, candidatePid, pid, this.mgr.getGeneration(),
      this.mgr.loadedPageStart, this.mgr.loadedPageEnd, this.mgr.posts.length, String(this.authorOnly)
    )
    if (pid.length > 0) {
      if (this.mgr.findPostIndex(parseInt(pid, 10)) >= 0) {
        this.scrollToPid(pid)
        return
      }
      if (this.authorOnly) {
        appStore.showToast('只看楼主模式下不可见')
        return
      }
      // 用户显式的新定位意图（§5.1 约束的是「回复后刷新不得继承旧 pid」，此处是新意图）
      this.pendingTargetPid = pid
      this.singlePostFallback = false
      this.loadPosts(Math.max(this.mgr.totalPages, 1), ThreadLoadMode.REPLACE)
      return
    }
    if (this.authorOnly) {
      appStore.showToast('只看楼主模式下不可见')
      return
    }
    // 无已知 pid：加载服务端末页并定位其最后一个楼层
    this.pendingTargetLastPost = true
    this.pendingTargetPid = ''
    this.singlePostFallback = false
    this.loadPosts(Math.max(this.mgr.totalPages, 1), ThreadLoadMode.REPLACE)
  }

  /**
   * 是否由「保存的帖子」离线存档来源打开：本地存档模式下隐藏与在线
   * 收藏/保存冲突的功能入口（收藏到…、离线保存帖子）。
   *
   * @returns 是否离线存档来源
   */
  private isSavedSource(): boolean {
    return isSavedThreadSource(this.threadSource)
  }

  /**
   * 打开「保存帖子」对话框（选择保存的页范围）。
   */
  private openSaveThreadDialog(): void {
    if (this.threadTid.length === 0) {
      return
    }
    this.saveRangeValid = false
    this.saveStartPage = -1
    this.saveEndPage = -1
    this.saveDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: CustomContentDialog({
        primaryTitle: '保存帖子',
        contentBuilder: (): void => { this.saveThreadContent() },
        buttons: [
          { value: '取消' },
          {
            value: '保存',
            fontColor: AppColors.white,
            background: AppColors.primary,
            action: (): void => {
              // 官方对话框模板的按钮不支持动态 disabled，页范围合法性在提交时判定
              if (!this.saveRangeValid || this.saveStartPage < 1 || this.saveEndPage < this.saveStartPage) {
                appStore.showToast('页范围无效')
                return
              }
              this.startSaveThread(this.threadTid, this.saveStartPage, this.saveEndPage)
            }
          }
        ]
      }),
      autoCancel: true
    })
    this.saveDialogController?.open()
  }

  /** 保存帖子弹窗的自定义内容（官方 CustomContentDialog 的 contentBuilder）。 */
  @Builder
  saveThreadContent() {
    SaveThreadContent({
      tid: this.threadTid,
      initialSubject: this.threadSubject,
      onRangeChange: (canSave: boolean, startPage: number, endPage: number): void => {
        this.saveRangeValid = canSave
        this.saveStartPage = startPage
        this.saveEndPage = endPage
      }
    })
  }

  /**
   * 启动后台保存任务；结果以 Toast 提示（进度由全局指示组件展示）。
   */
  private startSaveThread(tid: string, startPage: number, endPage: number): void {
    saveThreadWithToast(tid, startPage, endPage)
  }

  // ==================== 跟踪帖子更新 ====================

  /**
   * 当前帖子是否正在跟踪（更多菜单「跟踪帖子更新」的激活态）。
   *
   * 显式读取 `trackedThreadVersion` 以建立响应式依赖：跟踪状态可能由对话框、
   * 收藏面板等多处改变，只查 `trackedThreadStore`（非响应式数据）不会触发本面板重绘，
   * 菜单激活态就可能停在旧值。
   *
   * @returns 是否已跟踪
   */
  private isTrackingCurrentThread(): boolean {
    const version: number = this.trackedThreadVersion
    return version >= 0 && appStore.isThreadTracked(this.threadTid)
  }

  /**
   * 路由是否提供了可用于「只看楼主」首屏过滤的楼主身份。
   *
   * 普通帖看 uid；匿名帖 uid 是页内局部负数，必须靠稳定 `authorKey` 本地过滤。
   * 两者都没有时（例如树页抓取结果缺 threadInfo）宁可关闭过滤，也不能让菜单显示
   * 激活态却请求/展示全部楼层。
   *
   * @returns 是否可用
   */
  private hasUsableAuthorIdentityInit(): boolean {
    // 匿名帖的 uid 是页内局部负数，只有稳定 authorKey 能用于本地过滤
    if (isAuthorKeyUsable(this.authorKeyInit)) {
      return true
    }
    const numericId: number = Number(this.authorIdInit)
    return this.authorIdInit.length > 0 && this.authorIdInit !== '0' &&
      Number.isFinite(numericId) && numericId > 0
  }

  /**
   * 当前主题是否为匿名主题（楼主身份只能靠匿名编码名识别）。
   *
   * 与官方 `CurrentTopic.isAnonymity()` 同一语义面：官方判 `tAuthorId == "-1"`
   * （匿名主题的 tAuthorId 恒为该哨兵），这里用两个可用信号：
   * - 楼主稳定标识是 `#anony_` 编码名（最可靠，来自 `__T.authorKey`）；
   * - 楼主 uid 为负数（匿名楼的页内局部号，`-1`/`-2`…），兜底解析器未给出 authorKey 的场景。
   *
   * @returns 匿名主题时为 true
   */
  private isAnonymousTopicAuthor(): boolean {
    if (this.threadAuthorKey.startsWith(ANONYMOUS_NAME_PREFIX)) {
      return true
    }
    if (this.threadAuthorId.length === 0) {
      return false
    }
    const numeric: number = Number(this.threadAuthorId)
    return !isNaN(numeric) && numeric < 0
  }

  /**
   * 当前是否已有可用于「只看楼主」过滤的楼主身份。
   *
   * 与路由初值判定 {@link hasUsableAuthorIdentityInit} 同一判据，但作用于运行态：
   * 普通帖看 uid（`threadAuthorId`），匿名帖看稳定 `authorKey`（`hasThreadAuthorKey`）。
   * 两者都没有时既发不出 authorid，也没有本地过滤依据，只能拒绝开启。
   *
   * @returns 可用时为 true
   */
  private hasAuthorFilterIdentity(): boolean {
    if (this.hasThreadAuthorKey) {
      return true
    }
    if (this.threadAuthorId.length === 0 || this.threadAuthorId === '0') {
      return false
    }
    const numeric: number = Number(this.threadAuthorId)
    return !isNaN(numeric)
  }

  /**
   * 打开「跟踪帖子更新」对话框（更多菜单入口）。
   *
   * 未跟踪：用途说明 + 跟踪时长选择 + 「开始跟踪」；
   * 已跟踪：额外展示状态卡（剩余天数 / 回复数 / 未读 / 上次检查）与内容区「停止跟踪」。
   *
   * 初始跟踪天数取该帖已跟踪设置（未跟踪时用默认 2 天），保证"重新打开改天数"时
   * 看到的是当前生效值而不是默认值。
   */
  private openTrackDialog(): void {
    if (this.threadTid.length === 0) {
      return
    }
    if (!appStore.auth.isAuthenticated) {
      appStore.showToast('请先登录')
      return
    }
    const existing: TrackedThread | null = appStore.getTrackedThread(this.threadTid)
    const isTracked: boolean = existing !== null
    this.trackKeepDays = isTracked && existing !== null && existing.keepDays > 0
      ? existing.keepDays
      : TRACK_DEFAULT_KEEP_DAYS
    this.trackDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: CustomContentDialog({
        primaryTitle: '跟踪帖子更新',
        contentBuilder: (): void => { this.trackContent() },
        buttons: [
          { value: '取消' },
          {
            value: isTracked ? '保存' : '开始跟踪',
            fontColor: AppColors.white,
            background: AppColors.primary,
            action: (): void => {
              this.startTrackThread()
            }
          }
        ]
      }),
      autoCancel: true
    })
    this.trackDialogController?.open()
  }

  /**
   * 打开 AI 任务选择（帖子入口）。
   *
   * 只有一个候选任务时直接启动，多个时弹窗选择；没有候选任务时按自由对话处理。
   *
   * @param p - 楼层
   */
  private beginAiSummarize(p: PostInfo): void {
    const aiValidationMessage: string = getActiveAiValidationMessage()
    if (aiValidationMessage.length > 0) {
      appStore.showToast(aiValidationMessage)
      return
    }
    const subject: string = resolveFloorSubject(p)
    const bodyText: string = bbNodesToPlainText(getCachedBBNodes(p.content))
    const plainText: string = subject.length > 0 ? subject + '\n' + bodyText : bodyText
    if (plainText.trim().length === 0) {
      appStore.showToast('该楼层没有可处理的内容')
      return
    }
    const tasks: AiAgentPreset[] = appStore.settingsStore.listAiPresetsByEntry(PRESET_ENTRY_THREAD)
    this.aiTaskPost = p
    if (tasks.length === 0) {
      this.launchAiTask(null, p, 'AI 助手')
      return
    }
    if (tasks.length === 1) {
      this.launchAiTask(tasks[0], p, tasks[0].name)
      return
    }
    const next: AiAgentPreset[] = []
    for (let i: number = 0; i < tasks.length; i++) {
      next.push(tasks[i])
    }
    this.aiTasks = next
    this.aiTaskDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: this.quoteDialogStack.maskColor(),
      builder: CustomContentDialog({
        primaryTitle: '选择 AI 任务',
        contentBuilder: (): void => { this.aiTaskContent() },
        buttons: [{ value: '取消' }]
      }),
      autoCancel: true
    })
    this.aiTaskDialogController.open()
  }

  /**
   * 启动一个 AI 任务。
   *
   * @param preset - 任务（null 表示自由对话）
   * @param p - 楼层
   * @param title - 导航栏标题
   */
  private launchAiTask(preset: AiAgentPreset | null, p: PostInfo, title: string): void {
    TtsPlayer.stop()
    // AI 对话是独立页面，真正离开当前帖：关闭引用弹窗栈。
    this.quoteDialogStack.closeAll()
    const presetId: string = preset !== null ? preset.id : ''
    /*
     * 首条消息只负责「定位数据 + 交给任务」，输出结构完全由任务的系统提示词决定。
     *
     * 旧实现在这里给内置「帖子总结」写死了「核心观点 / 关键信息 / 逻辑脉络 /
     * 一句话总结」四段，用户改完任务的系统提示词后，这条用户消息仍会把模型拉回
     * 旧结构，表现为「设置里保存的提示词没生效」。
     */
    const floorText: string = '当前帖子第 ' + p.lou.toString() + ' 楼（作者 ' + p.author + '）'
    const prompt: string = preset === null
      ? '请读取' + floorText + '的内容并总结；需要正文或其它楼层时，调用读帖工具读取。'
      : '请读取' + floorText + '的内容，按任务要求完成；需要正文或其它楼层时，调用读帖工具读取。'
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/ai/AiChatPage',
      params: {
        presetId: presetId,
        title: title,
        tid: this.threadTid,
        pid: p.pid.toString(),
        threadTitle: this.threadSubject,
        initialPrompt: prompt
      }
    })
  }

  /** AI 任务选择弹窗内容（列表与选中回调由页面负责，列表本身是共享构件）。 */
  @Builder
  aiTaskContent() {
    AiTaskPickerContent({
      tasks: this.aiTasks,
      onPick: (task: AiAgentPreset): void => {
        this.aiTaskDialogController?.close()
        const post: PostInfo | null = this.aiTaskPost
        if (post !== null) {
          this.launchAiTask(task, post, task.name)
        }
      }
    })
  }

  /** 跟踪对话框的自定义内容（官方 CustomContentDialog 的 contentBuilder）。 */
  @Builder
  trackContent() {
    ThreadTrackContent({
      tid: this.threadTid,
      onKeepDaysChange: (days: number): void => {
        this.trackKeepDays = days
      },
      onStopTrack: (): void => {
        this.trackDialogController?.close()
        appStore.untrackThread(this.threadTid)
        appStore.showToast('已停止跟踪')
      }
    })
  }

  /**
   * 提交跟踪设置：未跟踪则新建，已跟踪则只更新跟踪天数（不动已读基准）。
   *
   * 标题占位值（`'帖子'`）不作为真实标题入库，交给检查回填；占位判断留在页面，
   * 提交流程与树页共用 `submitThreadTrack`。
   */
  private startTrackThread(): void {
    const subject: string = this.threadSubject === '帖子' ? '' : this.threadSubject
    submitThreadTrack(this.threadTid, subject, findTopicAuthorName(this.mgr.posts),
      this.threadAuthorId, this.threadFid, this.trackKeepDays)
  }

  /**
   * 帖子页打开被跟踪的帖子后推进已读基准。
   *
   * 未跟踪的帖子不发任何请求；已跟踪的帖子先检查一次（受 1 分钟最小间隔节流）、
   * 再把已读基准推进到服务端最新回复数——用户此刻看到的就是最新内容，避免
   * 「刚看完又冒红点」。
   */
  private syncTrackedOnOpen(): void {
    if (this.threadTid.length === 0 || !appStore.auth.isAuthenticated) {
      return
    }
    if (!appStore.isThreadTracked(this.threadTid)) {
      return
    }
    appStore.markTrackedSeenOnOpen(this.threadTid).catch((error: Object): void => {
      logger.warn('跟踪已读推进失败 tid=%{public}s: %{public}s', this.threadTid, formatError(error))
    })
  }

  private async handleVote(post: PostInfo, value: number): Promise<VoteResult> {
    if (!appStore.auth.isAuthenticated) {
      appStore.showToast('请先登录')
      const result: VoteResult = new VoteResult()
      result.error = '请先登录'
      return result
    }
    const pidKey: string = String(post.pid)
    const wasUp: boolean = this.votedUpPids.has(pidKey)
    const wasDown: boolean = this.votedDownPids.has(pidKey)
    const result: VoteResult = await votePost(appStore.auth.token, Number(this.threadTid), post.pid, value)
    const expectedState: number = value === 1 ? (wasUp ? 0 : 1) : (wasDown ? 0 : -1)
    const effectiveState: number = result.ok ? expectedState : result.state
    if (result.ok) {
      const upPids = new Set(this.votedUpPids)
      const downPids = new Set(this.votedDownPids)
      if (effectiveState === 1) {
        upPids.add(pidKey)
        downPids.delete(pidKey)
      } else if (effectiveState === -1) {
        downPids.add(pidKey)
        upPids.delete(pidKey)
      } else {
        upPids.delete(pidKey)
        downPids.delete(pidKey)
      }
      this.votedUpPids = upPids
      this.votedDownPids = downPids
      appStore.saveVoteRecord(appStore.auth.uid, this.threadTid, upPids, downPids)
      const isUp: boolean = upPids.has(pidKey)
      const isDown: boolean = downPids.has(pidKey)
      const scoreDelta: number = (isUp ? 1 : 0) - (wasUp ? 1 : 0)
      const score2Delta: number = (isDown ? 1 : 0) - (wasDown ? 1 : 0)
      const postIndex: number = this.mgr.findPostIndex(post.pid)
      let baseScore: number = post.score
      let baseScore2: number = post.score_2
      if (postIndex >= 0) {
        baseScore = this.mgr.posts[postIndex].score
        baseScore2 = this.mgr.posts[postIndex].score_2
      } else {
        const snapshot: VoteSnapshot | undefined = readVoteSnapshot(appStore.auth.uid, post.pid)
        if (snapshot !== undefined) {
          baseScore = snapshot.score
          baseScore2 = snapshot.score2
        }
      }
      let nextScore: number = baseScore + scoreDelta
      let nextScore2: number = baseScore2 + score2Delta
      if (postIndex >= 0) {
        const updatedIndex: number = this.mgr.updateVoteScore(post.pid, scoreDelta, score2Delta)
        if (updatedIndex >= 0) {
          nextScore = this.mgr.posts[updatedIndex].score
          nextScore2 = this.mgr.posts[updatedIndex].score_2
        }
      }
      /* 页面列表、引用弹窗共享投票快照与分数：弹窗展示的楼层可能不在页面窗口内，
         因此以快照/窗口真源计算绝对分数后广播，避免各实例局部乐观状态分叉。 */
      this.quoteDialogStack.syncVote(post.pid, nextScore, nextScore2)
      publishVoteSnapshot(appStore.auth.uid, post.pid, isUp, isDown, nextScore, nextScore2)
      bumpAppStorageVersion(THREAD_VOTE_VERSION_KEY)
      if (result.message.length > 0) {
        appStore.showToast(result.message)
      }
      return result
    } else {
      appStore.showToast(result.error || '操作失败')
      return result
    }
  }

  private openImageViewer(urls: string[], index: number): void {
    if (this.canSwipePage() && (this.drag.horizontal || this.drag.vertical || this.slideX !== 0 || this.settling)) return
    dismissContentSelections()
    sharedOpenImageViewer(urls, index)
  }

  /**
   * 朗读楼层正文。
   *
   * 列表页渲染的是原始 `content`（引用区未被剥离），因此读的也是原始正文；递进树页读
   * 已剥离引用区的 `displayContent`（见其 `readAloud`）。播控元数据两侧共用
   * `buildReadAloudMetadata`。
   *
   * @param p - 楼层
   */
  private readAloud(p: PostInfo): void {
    const subject: string = resolveFloorSubject(p)
    const bodyText: string = bbNodesToPlainText(getCachedBBNodes(p.content))
    const plainText: string = subject.length > 0 ? subject + '。' + bodyText : bodyText
    if (plainText.trim().length === 0) {
      appStore.showToast('该楼层没有可朗读的内容')
      return
    }
    TtsPlayer.speak(plainText, p.pid, true,
      buildReadAloudMetadata(this.threadTid, this.threadSubject, p))
  }

  private openQuotedFloor(pid: number, page: number): void {
    const tid = this.threadTid
    const known = this.mgr.posts
    const saved: boolean = this.isSavedSource()
    // 离线存档的页码换算是线上页码 → 存档页序，起点取存档自己的 startPage（不是固定 1）。
    let archiveStartPage: number = 0
    if (saved) {
      const archive: SavedThread | null = appStore.savedThreadStore.getByTid(tid)
      if (archive !== null) {
        archiveStartPage = resolveArchiveStartPage(archive.startPage)
      }
    }
    /* CustomDialogController 必须在本组件方法内构造（ArkUI 要求其处于 @Component 上下文；
       放进普通函数会失去组件上下文导致 open() 无效）。全局弹窗栈、遮罩与自愈登记保留。 */
    const layerId: number = this.quoteDialogStack.allocateId()
    const postSync: QuoteDialogPostSync = new QuoteDialogPostSync()
    const controller: CustomDialogController = new CustomDialogController({
      builder: QuotedFloorDialog({
        layerId: layerId,
        load: (): Promise<PostInfo> => readQuotedFloor(tid, pid, page, known, saved, archiveStartPage),
        renderPost: (post: PostInfo): void => { this.postItem(post, true) },
        postSync: postSync
      }),
      alignment: DialogAlignment.Center,
      autoCancel: true,
      width: '90%',
      cornerRadius: 24,
      backgroundColor: Color.Transparent,
      maskColor: this.quoteDialogStack.maskColor(),
      systemMaterial: UIMaterialManager.dialogMaterial,
      cancel: (): void => { this.quoteDialogStack.remove(layerId) }
    })
    this.quoteDialogStack.register(layerId, controller, postSync)
    controller.open()
  }

  private handleLinkClick(href: string, fromQuoteDialog: boolean = false): void {
    const link: InAppThreadLink | null = parseInAppThreadLink(href)
    // 仅指定页码的同帖链接走正常导航，避免把空 pid 当成主楼。
    if (appStore.settings.quoteDialogEnabled && link !== null && link.tid === this.threadTid &&
      (/^\d+$/.test(link.pid) || (link.pid === '' && link.page === ''))) {
      this.openQuotedFloor(Number(link.pid), Math.max(1, Number(link.page) || 1))
      return
    }
    // 非嵌套引用的导航/外链会离开当前阅读上下文；先关引用弹窗栈，避免其留在新页面上。
    // 资料卡链接（@ 用户名 / 用户中心）只在当前页弹资料卡、不切换活动页，与头像资料卡
    // 一致地保留引用弹窗栈；其余非嵌套引用链接（同帖定位、跨帖、网页/外链）会切走
    // 当前阅读上下文，先关闭引用弹窗栈。
    if (fromQuoteDialog && !isInPageProfileLink(href)) {
      this.quoteDialogStack.closeAll()
    }
    if (link !== null && link.tid === this.threadTid && link.pid.length > 0 && this.listMounted &&
      !this.listNavigationPending && !this.prependAnchorPending) {
      const linkPidNumber: number = parseInt(link.pid, 10)
      if (this.mgr.findPostIndex(linkPidNumber) >= 0) {
        logger.info(
          'quote-jump local tid=%{public}s pid=%{public}s gen=%{public}d window=%{public}d-%{public}d',
          this.threadTid, link.pid, this.mgr.getGeneration(),
          this.mgr.loadedPageStart, this.mgr.loadedPageEnd
        )
        this.scrollToPid(link.pid)
        return
      }
      // 离线存档模式：引用目标不在已保存的窗口内，不跳出离线上下文在线打开
      if (this.isSavedSource()) {
        appStore.showToast('该楼层未包含在存档中')
        return
      }
    }
    handleForumLink(href, this.getUIContext().getHostContext() as common.UIAbilityContext, (uid: string) => {
      this.showProfileCard(uid, 200, 200)
    })
  }

  /**
   * 楼层卡片（列表项内容）。
   *
   * 把 15 个回调的装配从 `build()` 里提出来，与树页的 `postCell` 同构：新增一个
   * `PostItem` 属性时只需改这一处。
   *
   * **按值传参的边界**：`post` 来自 `LazyForEach` 的数据源，项内容变化由数据源以
   * `pid_uiRev` 新键重建（见 `LazyForEach` 的键函数），不依赖 `@Builder` 的响应式刷新。
   * @Builder 内部经 `this` 读取的 **@State / @Prop**（投票态、握持态、页码、标题）仍会随
   * 状态变化刷新；但 `hasThreadAuthorKey` 是普通字段（非 @State），它单独变化不会触发重绘——
   * 这与提取前的内联写法完全一致，不是本处引入的（见 backlog A5）。
   *
   * @param post - 楼层
   * @param materialSurface - 是否位于系统材质弹窗内容层（由引用弹窗传入）
   */
  @Builder
  postItem(post: PostInfo, materialSurface: boolean = false) {
    PostItem({
      post: post,
      materialSurface: materialSurface,
      isVotedUp: this.votedUpPids.has(String(post.pid)),
      isVotedDown: this.votedDownPids.has(String(post.pid)),
      holdingHand: this.holdingStatus,
      onImageClick: (urls: string[], index: number): void => {
        this.openImageViewer(urls, index)
      },
      onLinkClick: (href: string): void => {
        this.handleLinkClick(href, materialSurface)
      },
      onVideoClick: (url: string): void => {
        this.handleLinkClick(url, materialSurface)
      },
      onProfileClick: (uid: string, screenX: number, screenY: number): void => {
        this.showProfileCard(uid, screenX, screenY)
      },
      onVote: (p: PostInfo, value: number): Promise<VoteResult> => {
        return this.handleVote(p, value)
      },
      onReply: (p: PostInfo): void => {
        replyManager.startFloorReply(p, Number(this.threadTid), this.threadFid, this.displayPage)
        floatingLayerStore.replyDialogTitle = replyManager.dialogTitle
        floatingLayerStore.replyOnSend = (text: string, isAnony: boolean): Promise<void> => {
          return this.handleReplySend(text, isAnony)
        }
        floatingLayerStore.editMode = false
        floatingLayerStore.push(FloatingPage.REPLY_DIALOG)
      },
      onEdit: (p: PostInfo): void => {
        replyManager.startEdit(p, Number(this.threadTid), this.threadFid)
        floatingLayerStore.replyDialogTitle = replyManager.dialogTitle
        floatingLayerStore.editMode = true
        floatingLayerStore.editInitialContent = unescapeHtml(p.content).replace(/<br\s*\/?>/gi, '\n')
        floatingLayerStore.replyOnSend = (_text: string, _isAnony: boolean): Promise<void> => {
          return this.handleEditSend(_text, _isAnony)
        }
        floatingLayerStore.push(FloatingPage.REPLY_DIALOG)
      },
      onShare: (p: PostInfo): void => {
        let hostCtx: Context | undefined = this.getUIContext().getHostContext()
        if (hostCtx !== undefined) {
          let ctx: Context = hostCtx
          sharePost(ctx, p, this.threadSubject)
        }
      },
      onSummarize: (p: PostInfo): void => {
        this.beginAiSummarize(p)
      },
      onReadAloud: (p: PostInfo): void => {
        this.readAloud(p)
      },
      isTopicAuthor: isTopicAuthorPost(this.hasThreadAuthorKey, this.threadAuthorKey, post),
      isOwnPost: appStore.auth.isAuthenticated && String(post.authorid) === appStore.auth.uid,
    })
  }

  @Builder
  readingPane(pane: ThreadPane) {
    List({ scroller: pane.scroller }) {
      LazyForEach(pane.source, (post: PostInfo) => {
        ListItem() {
          this.postItem(post)
        }
      }, (post: PostInfo) => String(post.pid) + '_' + String(post.uiRev))
      this.LoadMoreFooter(pane)
    }
    .width('100%').height('100%')
    .translate({ x: this.slideX + (pane.id === this.activeId ? 0 : pane.page - this.displayPage) * this.listWidth })
    .hitTestBehavior(pane.id === this.activeId ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(pane.id === this.activeId ? 'auto' : 'no-hide-descendants')
    .contentStartOffset(TitleScrollEffect.getContentStartOffset(this.statusBarHeight))
    .scrollBar(BarState.Off)
    .divider({ strokeWidth: 0.5, color: AppColors.separator })
    .contentEndOffset(pane.id === this.activeId ? this.resumeSpace : pane.space)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .onTouch((event: TouchEvent): void => this.handleListTouch(event))
    /* 使用普通 gesture（默认子级优先）：正文代码块 / 宽表的内层横向 Scroll 先识别，
       避免 priorityGesture 抢占内层横向滚动。父级 List 自身纵向滚动与横向翻页手势
       仍由方向仲裁决定，滑页方向/距离/边缘回弹与点击行为保持不变。 */
    .gesture(
      PanGesture({ fingers: 1, direction: this.canSwipePage() ? PanDirection.Horizontal : PanDirection.None, distance: 14 })
        .onActionStart((event: GestureEvent): void => {
          if (this.settling) return
          this.slideGeneration = this.mgr.getGeneration()
          this.updateSlide(event)
        })
        .onActionUpdate((event: GestureEvent): void => this.updateSlide(event))
        .onActionEnd((event: GestureEvent): void => {
          this.updateSlide(event)
          this.finishSlide(false)
        })
        .onActionCancel((): void => this.finishSlide(true))
    )
    .cachedCount(6)
    .maintainVisibleContentPosition(true)
    .linearGradientBlur(
      TitleScrollEffect.getBlurRadius(pane.id === this.activeId ? this.titleScrollEffectProgress : pane.blur),
      {
        fractionStops: this.getTitleBlurStops(),
        direction: GradientDirection.Bottom
      }
    )
    .onAreaChange((_oldValue: Area, newValue: Area): void => {
      if (typeof newValue.width === 'number') this.listWidth = newValue.width
      if (typeof newValue.height === 'number' && newValue.height > 0 &&
        newValue.height !== this.listViewportHeight) {
        this.listViewportHeight = newValue.height
      }
    })
    .onWillScroll((_offset: number, _state: ScrollState, source: ScrollSource): void => {
      if (pane.id !== this.activeId) return
      /* 手动拖拽 / 惯性 / 滚动条滚动时收文本选区；SelectionContainer 拖选区手柄到边缘触发的
         自动滚动（ScrollSource.OTHER_USER_INPUT）必须保留选区，否则到边界第一帧就会把选区清掉。
         详见 `common/components/bbcode/BBCodeSelectionSession.ets`。 */
      dismissTextSelectionForScrollSource(source)
    })
    .onDidScroll((): void => {
      if (pane.id !== this.activeId) {
        pane.blur = TitleScrollEffect.getProgress(pane.scroller.currentOffset().yOffset, this.statusBarHeight)
        return
      }
      this.scheduleTitleScrollEffectSync()
      /* 正文图片识图选取态不允许跨滚动存活：系统在滚动过程中只是把文本菜单临时收起、
         松手又放出来，只有主动拆掉分析器才收得干净。选取态可能属于**任意楼层**（滚动
         起点甚至不在那一层），所以走全局登记表而不是组件内自查；无会话时本调用只是
         一次空数组判断，逐帧调用没有开销。文本选区按滚动来源在 `onWillScroll` 中处理
         （手动滚动清、选区自动滚动保留）。详见 `common/media/ImageAnalyzerSession.ets`。 */
      dismissAnalyzerSessions()
    })
    .onAppear((): void => {
      pane.mounted = true
      /* 首次挂载无论是否 active 都按历史锚点恢复：快速滑动时新 pane 可能同批变成 active，
         active 分支曾跳过恢复，导致回退页丢失页内位置。 */
      if (pane.pendingRestore) {
        this.restorePaneAnchor(pane)
      }
      if (pane.id !== this.activeId) {
        return
      }
      this.listMounted = true
      this.scheduleTitleScrollEffectSync()
      logger.info(
        'list lifecycle appear tid=%{public}s gen=%{public}d window=%{public}d-%{public}d posts=%{public}d ' +
          'navPending=%{public}s anchorPending=%{public}s',
        this.threadTid, this.mgr.getGeneration(), this.mgr.loadedPageStart, this.mgr.loadedPageEnd,
        this.mgr.posts.length, String(this.listNavigationPending), String(this.prependAnchorPending)
      )
      this.scheduleListNavigation()
      this.schedulePrependAnchorRestore()
    })
    .onDisAppear((): void => {
      pane.mounted = false
      if (pane.id !== this.activeId) return
      this.listMounted = false
      logger.info(
        'list lifecycle disappear tid=%{public}s gen=%{public}d loading=%{public}s error=%{public}s ' +
          'navPending=%{public}s anchorPending=%{public}s',
        this.threadTid, this.mgr.getGeneration(), String(this.isLoading), String(this.hasError),
        String(this.listNavigationPending), String(this.prependAnchorPending)
      )
    })
    .onScrollIndex((start: number, end: number, center: number): void => {
      if (pane.id !== this.activeId) {
        if (pane.pendingRestore && pane.restoreScrollIssued) {
          pane.restoreScrollObserved = true
        }
        pane.start = start
        pane.center = center
        pane.end = end
        return
      }
      if (this.prependAnchorPending || this.listNavigationPending ||
        (pane.pendingRestore && !pane.restoreScrollIssued)) {
        if (logger.isVerbose()) {
          logger.verbose(
            'scroll-index ignored tid=%{public}s gen=%{public}d start=%{public}d ' +
              'end=%{public}d center=%{public}d navPending=%{public}s anchorPending=%{public}s restoring=%{public}s',
            this.threadTid, this.mgr.getGeneration(), start, end, center,
            String(this.listNavigationPending), String(this.prependAnchorPending), String(pane.pendingRestore)
          )
        }
        // 定位/前插事务期间不更新可见索引、不协调边缘加载、不记录阅读进度，
        // 与 reconcile 的暂停语义保持一致（THREAD_DESIGN §5.2）
        return
      }
      if (pane.pendingRestore) {
        pane.restoreScrollObserved = true
      }
      this.lastScrollStart = start
      this.lastScrollCenter = center
      this.lastScrollEnd = end
      pane.start = start
      pane.center = center
      pane.end = end
      this.displayPage = this.mgr.getDisplayPage(center)
      /* 滑页模式一页一 List：管理器窗口始终只含当前 pane 页，刷新与静默合并都不得
         追加后续页，因此这里不再根据 displayPage 改写 pane.page 或重建驻留 pane。 */
      if (logger.isVerbose()) {
        logger.verbose(
          'scroll-index tid=%{public}s gen=%{public}d start=%{public}d end=%{public}d center=%{public}d ' +
            'display=%{public}d window=%{public}d-%{public}d posts=%{public}d',
          this.threadTid, this.mgr.getGeneration(), start, end, center, this.displayPage,
          this.mgr.loadedPageStart, this.mgr.loadedPageEnd, this.mgr.posts.length
        )
      }
      this.reconcile()
      this.scheduleProgressRecord()
    })
  }

  build() {
    Stack() {
      if (this.isLoading || this.hasError) {
        Column() {
          if (this.isLoading) {
            this.LoadingState()
          } else {
            this.ErrorState()
          }
        }.width('100%').height('100%')
      } else {
        Stack() {
          if (this.slideX && !this.paneAt(this.displayPage - Math.sign(this.slideX))) {
            LoadingProgress().width(30).height(30)
              .translate({ x: this.slideX - Math.sign(this.slideX) * this.listWidth })
              .hitTestBehavior(HitTestMode.None)
          }
          ForEach(this.panes, (pane: ThreadPane) => {
            this.readingPane(pane)
          }, (pane: ThreadPane) => String(pane.id))
        }.width('100%').height('100%').clip(true)
      }
      PullHint({ progress: Math.max(0, this.pullProgress), busy: Math.max(0, this.busyEdge),
        topInset: TitleScrollEffect.getContentStartOffset(this.statusBarHeight), bottomInset: this.navBarHeight })
      PanelNavBar({
        title: this.getVisibleThreadSubject(),
        expandableTitle: true,
        rightIcon: $r('app.media.icon_more'),
        scrollEffectProgress: this.titleScrollEffectProgress,
        // 菜单在 PanelNavBar **内部**渲染、锚定这颗 more 按钮（36×36 系统组件）：挂在标题栏整体上时，
        // 折叠屏多列路由下菜单会被算到窗口左侧。两参 bindMenu 下开合由系统持有，本组件不再持有显隐
        // 状态，按钮的 onClick 也因此不需要（此前"本地取反 + 系统回写"两个真源会互相打架）。
        hasMenu: true,
        menuItemsProvider: (): NavBarMenuItem[] => this.moreMenuItems()
      })
        .width('100%').position({ x: 0, y: 0 })

      this.BottomBar()

    }
    .width('100%').height('100%').backgroundColor(AppColors.bg).alignContent(Alignment.BottomEnd)
    .clip(true).id('threadPanelRoot')
  }

  /**
   * 更多菜单项（菜单本体在 `PanelNavBar` **内部**渲染，锚点是那颗 more 按钮）。
   *
   * 材质由 `MenuOptions.systemMaterial` 的系统沉浸材质承担（**菜单控制**属 Release 允许
   * 「页面内全部区域」生效的弹窗类接口）。回调一律写成**箭头函数**：菜单项在 `PanelNavBar`
   * 实例上渲染，只有箭头函数才能把 `this` 固定在本组件上（见 `NavBarMenuItem` 的说明）。
   *
   * 这里**不再需要**在回调里关闭菜单：两参 `bindMenu` 由系统持有开合，点菜单项后系统自会收起。
   *
   * ## 排序与装配位置
   *
   * 菜单顺序与离线裁剪规则两页同构，已抽到
   * `common/components/thread-menu/ThreadMenuItems.ets`（`buildThreadMenuItems`）：
   * 订阅三项 → 阅读视图两项 → 外部动作两项。本方法只负责把**本页当前状态与回调**装进
   * `ThreadMenuHost`；每一项点下去做什么仍留在本组件——「只看楼主」的前置检查与重载、
   * 分享时 UIContext 的取值、切换阅读的目标页面都不与树页共用。
   *
   * 视图组只有两个状态开关，**不再提供菜单内刷新**：整页重载不放进更多菜单，避免与
   * 状态开关相邻误触；需要重载时走页内既有路径（错误态重试）。
   *
   * @returns 菜单项
   */
  private moreMenuItems(): NavBarMenuItem[] {
    const host: ThreadMenuHost = new ThreadMenuHost()
    host.threadTid = this.threadTid
    host.savedSource = this.isSavedSource()
    host.favoriteLabel = favoriteMenuLabel(this.favoriteState)
    host.trackingActive = this.isTrackingCurrentThread()
    host.authorOnlyActive = this.authorOnly
    host.switchReadingLabel = '切换为递进树阅读'
    // 列表页无需强制替换：`navigateActivity` 对 thread 类型本身就替换栈顶 thread 条目
    host.replaceEntryOnOpenOnline = false
    host.onOpenSave = (): void => {
      this.openSaveThreadDialog()
    }
    host.onOpenTrack = (): void => {
      this.openTrackDialog()
    }
    host.onToggleAuthorOnly = (): void => {
      // 与官方同一前置条件：主题作者身份未知时不允许进入只看楼主（官方
      // `onAuthor()` 在 currentTopic 为空时直接 return）。否则菜单会亮着激活态，
      // 而请求既没有 authorid 也没有本地过滤，实际显示的仍是全部楼层。
      if (!this.authorOnly && !this.hasAuthorFilterIdentity()) {
        appStore.showToast('楼主身份尚未加载，请稍后重试')
        return
      }
      this.authorOnly = !this.authorOnly
      this.pendingTargetPid = ''
      this.singlePostFallback = false
      this.pendingTargetLastPost = false
      this.loadPosts(1, ThreadLoadMode.REPLACE)
    }
    host.onSwitchReading = (): void => {
      this.switchToTreeReading()
    }
    host.onShare = (): void => {
      let hostCtx: Context | undefined = this.getUIContext().getHostContext()
      if (hostCtx !== undefined) {
        let ctx: Context = hostCtx
        shareThread(ctx, Number(this.threadTid), this.threadSubject)
      }
    }
    return buildThreadMenuItems(host)
  }

  /**
   * 切换为递进树阅读（更多菜单与一次性引导弹窗共用）。
   *
   * 两种阅读样式**互斥**：`navigateActivity(screen, true)` 原地替换当前列表页条目，
   * 列表页实例随替换销毁（`aboutToDisappear` 已补记阅读进度）；返回时直接回主题列表，
   * 不会退回列表阅读。
   *
   * **不携带列表当前楼层**：树页按自己的 `tree_reading_progress` 恢复（无记录则顶部）；
   * 只看楼主、楼主身份与路由来源随路由透传——树页抓完全帖前也能维持过滤状态，
   * 加载中再切回列表时不会把「只看楼主」丢掉。
   *
   * 离线存档来源同样走这里：树页对 `ThreadSource.SAVED` 用本地存档数据源
   * （`getSavedThreadTreeResult`），不需要网络与登录。
   */
  private switchToTreeReading(): void {
    routerStore.navigateActivity(
      Screen.threadTree(this.threadTid, '', this.authorOnly, this.threadSource,
        this.threadAuthorId, this.threadAuthorKey),
      true
    )
  }

  // ==================== 递进树一次性引导 ====================

  /**
   * 首次打开帖子时引导用户认识「递进树」阅读模式（全局只提示一次）。
   *
   * 触发条件（全部满足才弹）：
   * - 设备上从未提示过（meta 中的 `treeGuideAcknowledged`，跨启动有效、不随登出重置）；
   * - 当前是普通在线帖子页，不是离线存档（离线回看不是「发现新功能」的场景，
   *   且存档树入口已在更多菜单里，弹引导反而打断回看）；
   * - 当前不在递进树默认样式下（默认树样式的用户打开帖子直接进树页，由树页侧静默置位）。
   *
   * **先置位、再弹窗**：标记是同步内存赋值，多列 / 多实例同时到达首屏时，后到的实例
   * 立刻看到 true 而不再弹，因此同一瞬间不会叠出多个引导弹窗。
   */
  private maybeShowTreeReadingGuide(): void {
    if (this.treeGuideChecked) {
      return
    }
    this.treeGuideChecked = true
    const shouldShow: boolean = ThreadTreeGuidePolicy.shouldShow(
      appStore.treeGuideAcknowledged, this.isSavedSource(), appStore.settings.threadRenderMode
    )
    if (!shouldShow) {
      return
    }
    appStore.acknowledgeTreeGuide().catch((e: Error): void => {
      logger.warn('acknowledge tree guide failed: %{public}s', formatError(e))
    })
    this.openTreeReadingGuide()
  }

  /**
   * 打开「递进树」引导弹窗。
   *
   * 背板走系统沉浸材质（与工程其它弹窗同一配方：背景透明 + `dialogMaterial` + 统一遮罩），
   * 内容区不叠背景色。文案只讲用户能感知到的两件事：树是什么、从哪里进。
   */
  private openTreeReadingGuide(): void {
    this.treeGuideDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: CustomContentDialog({
        primaryTitle: '新增阅读方式：递进树',
        contentBuilder: (): void => { this.treeReadingGuideContent() },
        buttons: [
          { value: '知道了' },
          {
            value: '试试递进树',
            fontColor: AppColors.white,
            background: AppColors.primary,
            action: (): void => {
              this.switchToTreeReading()
            }
          }
        ]
      }),
      autoCancel: true
    })
    this.treeGuideDialogController?.open()
  }

  /** 「递进树」引导弹窗的自定义内容（官方 CustomContentDialog 的 contentBuilder）。 */
  @Builder
  treeReadingGuideContent() {
    Column({ space: 10 }) {
      Text('帖子新增「递进树」阅读：按楼层之间的回复关系，把回复挂到被回复的楼层下面，长帖的讨论脉络一眼就能看清。')
        .fontSize(14)
        /* 浮层内文字取系统前景色而不是应用暖棕阶：半透明玻璃之上降调色可读性不足
           （见 ThreadTrackDialogs 文件头的取色约定） */
        .fontColor(UIMaterialManager.adaptiveForeground)
        .lineHeight(21)
        .width('100%')
      Text('入口：帖子右上角「更多」菜单 →「切换为递进树阅读」；也可以在「设置 → 帖子阅读样式」里把它设为默认。')
        .fontSize(13)
        .fontColor(UIMaterialManager.adaptiveForeground)
        .lineHeight(20)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /**
   * 页码选择气泡内容（官方 `bindPopup` 承载，选项见 {@link pagePickerOptions}）。
   *
   * 面板**本体**的材质由 `CustomPopupOptions.systemMaterial` 的系统沉浸材质承担（**Popup 控制**
   * 属 Release 允许「页面内全部区域」生效的弹窗类接口）。气泡内部按层级契约分工：页码是普通
   * `Text`，不参与系统材质；跳转输入框走内容层材质 `dialogFieldMaterial`（半透明填充 + 极淡描边，
   * **不做背景模糊**——系统材质已经糊过背景，再叠一次是二次糊化）。
   *
   * 全屏遮罩与「点击空白关闭」改由气泡自身的 `mask` / `autoCancel` 承担，内容里不再自绘遮罩层。
   */
  @Builder
  PagePicker() {
    Column() {
      Text('选择页面').fontSize(14).fontColor(AppColors.textPrimary).fontWeight(FontWeight.Bold)
        .padding({ top: 12, bottom: 8 }).width('100%').textAlign(TextAlign.Center)
      Divider().color(AppColors.separator)
      Scroll() {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Start }) {
          ForEach(this.buildPageArray(), (p: number) => {
            if (p === PAGE_PICKER_ELLIPSIS) {
              Text('…').fontSize(15)
                .fontColor(AppColors.textSecondary)
                .width(40).height(40).textAlign(TextAlign.Center)
            } else {
              Text(String(p)).fontSize(15)
                .fontColor(p === this.pagePickerCurrentPage ? AppColors.primary : AppColors.textPrimary)
                .fontWeight(p === this.pagePickerCurrentPage ? FontWeight.Bold : FontWeight.Regular)
                .width(40).height(40).textAlign(TextAlign.Center).borderRadius(20)
                .border({
                  width: p === this.pagePickerCurrentPage ? 1.5 : 0,
                  color: AppColors.primary
                })
                .onClick(() => {
                  if (this.pagePickerOnSelect) {
                    this.pagePickerOnSelect(p)
                  }
                  this.showPagePicker = false
                })
            }
          }, (p: number) => String(p))
        }.width('100%')
      }.width('100%')
        .height(this.pagePickerTotalPages > PAGE_PICKER_MAX_DIRECT ? 84 : 120)
        .align(Alignment.TopStart)
      if (this.pagePickerTotalPages > PAGE_PICKER_MAX_DIRECT) {
        Divider().color(AppColors.separator)
        Row() {
          TextInput({ text: this.pagePickerInput, placeholder: '输入页码' })
            .type(InputType.Number)
            .fontSize(14)
            .fontColor(UIMaterialManager.inputForeground)
            .placeholderColor(UIMaterialManager.adaptiveSecondaryForeground)
            .caretColor(UIMaterialManager.inputForeground)
            .keyboardAppearance(resolveKeyboardAppearance(this.effectiveColorMode))
            .onChange((value: string) => { this.pagePickerInput = value })
            .onSubmit(() => { this.jumpToPageByInput() })
            // 高度取 36 而不是 32：TextInput 自带上下内边距，32vp 会把 14vp 的正文/占位文字
            // 压到贴边（实机现象：占位文字下缘被裁掉一点）
            .height(36).layoutWeight(1)
            .attributeModifier(UIMaterialManager.dialogFieldMaterial)
          Text('跳转').fontSize(14).fontColor(AppColors.primary).fontWeight(FontWeight.Medium)
            .height(36).padding({ left: 10 })
            .onClick(() => { this.jumpToPageByInput() })
        }.width('100%').padding({ top: 8 }).alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    // 底部留 12vp：气泡圆角为 12vp，内容只留 8vp 时输入框下缘会被圆角切到
    .padding({ left: 10, right: 10, bottom: 12 })
  }

  /**
   * 页码选择气泡选项。
   *
   * 锚点是底部分页条里的「到」（`bindPopup` 挂在它身上），`Placement.Top` 让气泡向上弹出并
   * 由系统按锚点几何自动落位：右手握持贴右下、左手握持贴左下，不再需要按 `holdingStatus`
   * 手算左右定位，也不再需要固定 220×180 的手搓浮层。
   *
   * 两个必须显式设置的参数（官方默认值会与材质打架）：
   * - `backgroundBlurStyle: BlurStyle.NONE`——气泡默认带 `COMPONENT_ULTRA_THICK` 模糊背景，
   *   不清掉等于在系统材质之上再叠一层模糊；
   * - `popupColor: Color.Transparent`——气泡默认背景是「透明 + 模糊」，显式置透明确保背板层
   *   完全让位给材质（内容层的不透明色会盖住材质）。
   *
   * @returns 气泡选项
   */
  private pagePickerOptions(): CustomPopupOptions {
    const options: CustomPopupOptions = {
      // builder 必须传**构造器**，不能传构造结果：本方法是普通方法（非 UI 上下文），
      // 直接写 `this.PagePicker()` 会被立即执行、返回 void，气泡拿到空 builder → 整个气泡不渲染
      // （实机现象：点「到」没有任何反应）。用箭头函数把执行推迟到渲染期，与官方示例的
      // `builder: this.popupBuilder` 等价，也是本工程 `contentBuilder` 的同款写法（见 AGENTS.md）。
      builder: (): void => { this.PagePicker() },
      placement: Placement.Top,
      // 气泡底边与锚点之间的间距：锚点已改为整颗 40vp 胶囊，再留 12vp 即可明确脱离页码条
      targetSpace: 12,
      // 背板完全让位给系统材质（不做设备降级，见 UIMaterialManager 的约定说明）
      popupColor: Color.Transparent,
      backgroundBlurStyle: BlurStyle.NONE,
      enableArrow: false,
      radius: 12,
      width: 220,
      autoCancel: true,
      mask: false,
      systemMaterial: UIMaterialManager.popupMaterial,
      // 系统关闭气泡（点击外部 / 返回键 / 页面操作）后必须回写状态：不回写的话
      // showPagePicker 会一直停在 true，下次点「到」赋同一个值不触发刷新，气泡再也弹不出来
      onStateChange: (event) => {
        if (!event.isVisible) {
          this.showPagePicker = false
        }
      }
    }
    return options
  }

  private openPagePicker(): void {
    this.pagePickerCurrentPage = this.displayPage
    this.pagePickerTotalPages = this.mgr.totalPages
    this.pagePickerInput = ''
    this.pagePickerOnSelect = (page: number): void => {
      if (page !== this.displayPage) {
        this.navigateToPage(page, PageNavigationSource.PAGE_PICKER)
      }
    }
    this.showPagePicker = true
  }

  /**
   * 页码指示器的材质块宽度（vp）。
   *
   * HDS 材质宿主的 `barWidth` 必须是**显式值**——它不能像自绘玻璃那样由内容撑开。宽度按页码条的
   * 内容结构分档：每格 24 + 分隔线 1 +「到」`PAGE_BAR_GOTO_W` + 两端各 `PAGE_BAR_PAD` +
   * 元素间隙 4（元素之间的间隙由内容 Row 的 `SpaceBetween` 均分，所以这里要把间隙预算算进总宽）。
   * 多页时首页的省略号占一格，与中间页等宽。末页保留两格。
   */
  private pageBarWidth(): number {
    if (this.mgr.totalPages === 2) {
      // 「1 | 2」：两格 + 一条分隔线（3 个元素 → 2 个间隙）
      return 24 * 2 + 1 + PAGE_BAR_PAD * 2 + 4 * 2
    }
    if (this.displayPage === this.mgr.totalPages) {
      // 「前一页 | 末页• | 到」：两格 + 两条分隔线 +「到」（5 个元素 → 4 个间隙）
      return 24 * 2 + 1 * 2 + PAGE_BAR_GOTO_W + PAGE_BAR_PAD * 2 + 4 * 4
    }
    // 「1 | 2• | 3 | 到」：三格 + 三条分隔线 +「到」（7 个元素 → 6 个间隙）
    return 24 * 3 + 1 * 3 + PAGE_BAR_GOTO_W + PAGE_BAR_PAD * 2 + 4 * 6
  }

  /**
   * 底部分页条与回复按钮浮层（原 build() 内联块，结构搬移；材质改为 HDS 材质宿主）。
   *
   * 两块的背板都从自绘磨砂玻璃（`UIMaterialManager.fabMaterial`）换成 `HdsMaterialHost`
   * （→ `HdsTabs` 悬浮页签栏材质）：API 26 Release 收紧 `systemMaterial` 生效范围后，页面内容区
   * 的普通组件拿不到系统沉浸材质，HDS 材质是内容区唯一能拿到**真材质**的通道（见宿主文件头）。
   * 宿主默认与材质块逐像素重合，所以这一层的 `padding` / `justifyContent` 落点不变。
   */
  @Builder
  BottomBar() {
    // 页码条与回复按钮之间的 8vp 间距改由 Row 的 space 提供：自定义组件的**尾随闭包语法不允许**
    // 在闭包 `}` 之后直接跟属性链（`.margin(...)` 会报 "Declaration or statement expected"），
    // 所以间距不能再像自绘玻璃时代那样挂在页码条自身上。
    Row({ space: 8 }) {
      if (this.mgr.totalPages > 1) {
        // 页码指示器：整条胶囊的背板由 HDS 材质宿主承担（宽度分档见 pageBarWidth）。
        // 内部行沿用迁移前的缩进、未随包装层级重排，便于与 git 历史逐行比对。
        HdsMaterialHost({ barWidth: this.pageBarWidth(), barHeight: PAGE_BAR_H }) {
        Row() {
          if (this.mgr.totalPages === 2) {
            Stack() {
              Text('1').fontSize(14)
                .fontColor(this.displayPage === 1
                  ? UIMaterialManager.adaptiveForeground : UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(this.displayPage === 1 ? FontWeight.Bold : FontWeight.Regular)
              if (this.displayPage === 1) {
                Text('•').fontSize(10).fontColor(UIMaterialManager.adaptiveForeground)
                  .offset({ y: PAGE_BAR_DOT_OFFSET })
              }
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(1, PageNavigationSource.PAGER_BUTTON))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text('2').fontSize(14)
                .fontColor(this.displayPage === 2
                  ? UIMaterialManager.adaptiveForeground : UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(this.displayPage === 2 ? FontWeight.Bold : FontWeight.Regular)
              if (this.displayPage === 2) {
                Text('•').fontSize(10).fontColor(UIMaterialManager.adaptiveForeground)
                  .offset({ y: PAGE_BAR_DOT_OFFSET })
              }
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(2, PageNavigationSource.PAGER_BUTTON))
          } else if (this.displayPage === 1) {
            Stack() {
              Text('1').fontSize(14).fontColor(UIMaterialManager.adaptiveForeground).fontWeight(FontWeight.Bold)
              Text('•').fontSize(10).fontColor(UIMaterialManager.adaptiveForeground)
                .offset({ y: PAGE_BAR_DOT_OFFSET })
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(1, PageNavigationSource.PAGER_BUTTON))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text('2').fontSize(14).fontColor(UIMaterialManager.adaptiveSecondaryForeground).fontWeight(FontWeight.Regular)
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(2, PageNavigationSource.PAGER_BUTTON))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text('…').fontSize(14).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(FontWeight.Regular)
            }.width(24).height('100%')
              .accessibilityText('选择页码')
              .onClick(() => this.openPagePicker())
          } else if (this.displayPage === this.mgr.totalPages) {
            Stack() {
              Text(String(this.mgr.totalPages - 1)).fontSize(14)
                .fontColor(UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(FontWeight.Regular)
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(
                this.mgr.totalPages - 1, PageNavigationSource.PAGER_BUTTON
              ))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text(String(this.mgr.totalPages)).fontSize(14).fontColor(UIMaterialManager.adaptiveForeground)
                .fontWeight(FontWeight.Bold)
              Text('•').fontSize(10).fontColor(UIMaterialManager.adaptiveForeground)
                .offset({ y: PAGE_BAR_DOT_OFFSET })
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(this.mgr.totalPages, PageNavigationSource.PAGER_BUTTON))
          } else {
            Stack() {
              Text(String(this.displayPage - 1)).fontSize(14)
                .fontColor(UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(FontWeight.Regular)
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(this.displayPage - 1, PageNavigationSource.PAGER_BUTTON))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text(String(this.displayPage)).fontSize(14).fontColor(UIMaterialManager.adaptiveForeground)
                .fontWeight(FontWeight.Bold)
              Text('•').fontSize(10).fontColor(UIMaterialManager.adaptiveForeground)
                .offset({ y: PAGE_BAR_DOT_OFFSET })
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(this.displayPage, PageNavigationSource.PAGER_BUTTON))
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            Stack() {
              Text(String(this.displayPage + 1)).fontSize(14)
                .fontColor(UIMaterialManager.adaptiveSecondaryForeground)
                .fontWeight(FontWeight.Regular)
            }.width(24).height('100%')
              .onClick(() => this.navigateToPage(this.displayPage + 1, PageNavigationSource.PAGER_BUTTON))
          }
          if (this.mgr.totalPages > 2) {
            Divider().vertical(true).height(16).color(AppColors.dividerStrong)
            // 锚点必须是**整颗胶囊的高度**，不能是文字本身：气泡按锚点的布局矩形 + `placement`
            // 推导位置，而文字在 40vp 胶囊里是垂直居中的——拿文字当锚点时气泡底边会落进胶囊内部
            // （实机现象：气泡与页码条在纵向压住一点）。
            Stack() {
              Text('到').fontSize(13).fontColor(UIMaterialManager.adaptiveForeground)
            }
            .width(PAGE_BAR_GOTO_W).height('100%')
            // 页码选择气泡的锚点：气泡本体由系统沉浸材质承担（见 pagePickerOptions）
            .bindPopup(this.showPagePicker, this.pagePickerOptions())
            .onClick(() => this.openPagePicker())
          }
        }
        // 内容**铺满**整块材质（显式宽度 = 材质块宽度）：写 `'100%'` 时宽度会跟随 HDS 页签项的
        // 内边距，整条内容会一起偏移；铺满 + `SpaceBetween` 后，首尾元素各离边 `PAGE_BAR_PAD`，
        // 中间间隙均分——与父级怎么对齐无关。
        .width(this.pageBarWidth())
        // 高度**跟随页签项**、不写死 PAGE_BAR_H：HDS 悬浮栏的内容区高度与传入的 barHeight 未必相等，
        // 写死高度会被顶到内容区上沿，看起来就是"垂直方向没居中"（真机现象）。元素的垂直居中由
        // 下面的 alignItems 负责；`constraintSize.minHeight` 兜底——万一百分比解析不出来，
        // 仍然保持原来的 40vp。
        .height('100%')
        .constraintSize({ minHeight: PAGE_BAR_H })
        .padding({ left: PAGE_BAR_PAD, right: PAGE_BAR_PAD, top: 0, bottom: 0 })
        .alignItems(VerticalAlign.Center)
        .justifyContent(FlexAlign.SpaceBetween)
        // 垂直补偿：HDS 悬浮栏的内容区与材质块不同心，内容天生偏低（见 PAGE_BAR_CONTENT_OFFSET_Y）
        .offset({ y: PAGE_BAR_CONTENT_OFFSET_Y })
        }
      }

      if (!this.isSavedSource()) {
        HdsMaterialHost({
          barWidth: HDS_BAR_SIZE,
          barHeight: HDS_BAR_SIZE,
          onTap: () => { this.handleRefreshButton() }
        }) {
          Stack() {
            Image($r('app.media.icon_refresh')).width(20).height(20)
              .fillColor(UIMaterialManager.adaptiveForeground).draggable(false)
              .opacity(this.canRefreshNow() ? 1 : 0.45)
          }.width('100%').height('100%').alignContent(Alignment.Center)
          .accessibilityText('刷新回复')
        }
      }

      HdsMaterialHost({
        barWidth: HDS_BAR_SIZE,
        barHeight: HDS_BAR_SIZE,
        onTap: () => {
          replyManager.startThreadReply(Number(this.threadTid), this.threadFid)
          floatingLayerStore.replyDialogTitle = replyManager.dialogTitle
          floatingLayerStore.editMode = false
          floatingLayerStore.replyOnSend = (text: string, isAnony: boolean): Promise<void> => {
            return this.handleReplySend(text, isAnony)
          }
          floatingLayerStore.push(FloatingPage.REPLY_DIALOG)
        }
      }) {
        Stack() {
          Image($r('app.media.icon_reply'))
            .width(20).height(20).fillColor(UIMaterialManager.adaptiveForeground)
            // Image 的 draggable 自 API 10 起默认为 true：长按会被系统当成"拖拽图片"（吞掉长按手势）。
            // 材质块 / 玻璃按钮内的图标一律显式关掉（见 IMMERSIVE_LIGHT_DESIGN.md §12.9）
            .draggable(false)
        }
        .width('100%').height('100%').alignContent(Alignment.Center)
      }
    }
    .width('100%').padding({ left: 16, right: 16, bottom: 16 + this.navBarHeight }).alignItems(VerticalAlign.Center)
    .justifyContent(this.holdingStatus === HoldingHandStatus.LEFT_HAND_HELD ? FlexAlign.Start : FlexAlign.End)
    .translate({ y: this.barHidden ? 100 + this.navBarHeight : 0 })
    .opacity(this.barHidden ? 0 : 1)
    .animation({ duration: 240, curve: Curve.EaseInOut })
    .hitTestBehavior(this.barHidden ? HitTestMode.None : HitTestMode.Default)
  }


  /**
   * 加载中状态视图（原 build() 内联块，纯结构搬移，行为不变）。
   */
  @Builder
  LoadingState() {
    Column() {
      Column() {
        LoadingStateView()
      }.opacity(this.loadingContentOpacity)
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      .padding({ top: NAV_BAR_H + this.statusBarHeight })
    .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
  }

  /**
   * 加载失败状态视图（原 build() 内联块，纯结构搬移，行为不变）。
   */
  @Builder
  ErrorState() {
    Column() {
      ErrorStateView({
        msg: this.errorMsg,
        onRetry: (): Promise<void> => this.loadPosts(this.lastReplacePage, ThreadLoadMode.REPLACE)
      })
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      .padding({ top: NAV_BAR_H + this.statusBarHeight })
    .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
  }

  private footerPull(pane: ThreadPane): number {
    return pane.id === this.activeId ? Math.max(0, -this.pullProgress) : 0
  }

  /** 同一行随列表回弹，保持尾部高度不变，避免改变滚动边界。 */
  @Builder
  ReplyFooter(pane: ThreadPane) {
    Row() {
      if (pane.id === this.activeId && this.busyEdge < 0) {
        LoadingProgress().width(16).height(16).margin({ right: 8 })
        Text('正在刷新').fontSize(13).fontColor(AppColors.textPrimary)
      } else {
        Row() {
          Image($r('app.media.icon_refresh')).width(16).height(16).fillColor(AppColors.textPrimary)
            .rotate({ angle: -180 * Math.min(this.footerPull(pane), 1.35) })
        }
        .width(this.footerPull(pane) >= FOOTER_PULL_INTENT ? 24 : 0)
        .opacity(this.footerPull(pane) >= FOOTER_PULL_INTENT ? 1 : 0)
        .clip(true)
        .animation({ duration: 150, curve: Curve.EaseOut })
        Text(this.footerPull(pane) >= 1 ? '松开刷新' :
          this.footerPull(pane) >= FOOTER_PULL_INTENT ? '上拉刷新' : '已加载全部回复')
          .fontSize(13)
          .fontColor(this.footerPull(pane) >= FOOTER_PULL_INTENT ? AppColors.textPrimary : AppColors.textTertiary)
          .animation({ duration: 150, curve: Curve.EaseOut })
      }
    }
    .translate({ y: -6 * Math.min(1, this.footerPull(pane)) })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  LoadMoreFooter(pane: ThreadPane) {
    ListItem() {
      Column() {
        Row() {
          if (pane.id === this.activeId && this.isLoadingMore) {
            LoadingProgress().width(16).height(16).color(AppColors.textTertiary)
            Text('加载更多...').fontSize(13).fontColor(AppColors.textTertiary).margin({ left: 8 })
          } else if (pane.id === this.activeId) {
            if (this.busyEdge < 0 || (this.mgr.loadedPageEnd >= this.mgr.totalPages && this.mgr.posts.length > 0)) {
              this.ReplyFooter(pane)
            }
          } else if (pane.page === this.mgr.totalPages && pane.source.totalCount() > 0) {
            this.ReplyFooter(pane)
          }
        }.width('100%').justifyContent(FlexAlign.Center)
      }.width('100%').height(NAV_BAR_H).justifyContent(FlexAlign.Center)
    }
  }
}
