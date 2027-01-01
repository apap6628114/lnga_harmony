import { PostInfo } from '../../model/PostInfo'
import { PaginationManager } from './PaginationManager'

/** 编辑正文保护判定状态。 */
export class EditGuardState {
  /** 服务端仍是编辑前旧正文（read.php/CDN 缓存未失效）：保留本地乐观正文，不覆盖。 */
  static readonly STALE: number = 1
  /** 服务端返回归一化后的新正文（既非旧正文也非提交正文）：接受服务端内容。 */
  static readonly NORMALIZED: number = 2
  /** 服务端返回与提交正文一致：正常确认。 */
  static readonly CONFIRMED: number = 3
}

/**
 * 一次编辑的正文保护：同时记录编辑前旧正文与提交的新正文。
 *
 * 仅凭新正文无法区分「旧缓存」与「服务端归一化」——两者都不等于新正文。旧实现把
 * 所有不等于新正文的返回都视为旧缓存跳过，归一化分支因此恒不成立；同时携带
 * oldContent 后按三态判定：
 * - serverContent === oldContent → 旧缓存（STALE），保留乐观正文；
 * - serverContent === newContent → 确认（CONFIRMED），正常覆盖；
 * - 其余 → 服务端归一化正文（NORMALIZED），接受服务端内容。
 */
export class EditContentGuard {
  /** 被编辑楼层 pid（主楼在 HTML 通道可能为 0，不能用 > 0 判断是否有效）。 */
  pid: number = 0
  /** 编辑前正文（用于识别未失效的旧缓存）。 */
  oldContent: string = ''
  /** 编辑后提交的正文（乐观更新写入的内容）。 */
  newContent: string = ''
}

/** 一次编辑正文保护的判定结果。 */
export class EditGuardOutcome {
  /** 被编辑楼层 pid。 */
  pid: number = 0
  /** 判定状态，见 {@link EditGuardState}。 */
  state: number = EditGuardState.CONFIRMED
  /** 判定后生效的正文：旧缓存为提交正文，确认/归一化为服务端正文。 */
  content: string = ''
}

/**
 * 按三态编辑保护判定服务端返回的正文。
 *
 * `mergePage` 与 REPLACE 整页替换（{@link applyReplaceEditGuard}）共用这一纯逻辑，
 * 避免两处规则漂移：
 * - `serverContent === editGuard.newContent` → 确认（CONFIRMED），生效正文为服务端正文；
 * - `serverContent === editGuard.oldContent` → 旧缓存（STALE），生效正文为提交正文；
 * - 其余 → 服务端归一化（NORMALIZED），生效正文为服务端正文。
 *
 * @param serverContent - 服务端返回的正文
 * @param editGuard - 编辑保护（同时携带编辑前旧正文与提交的新正文）
 * @returns 判定结果（pid、状态与生效正文）
 */
export function judgeEditGuardContent(serverContent: string, editGuard: EditContentGuard): EditGuardOutcome {
  const outcome: EditGuardOutcome = new EditGuardOutcome()
  outcome.pid = editGuard.pid
  if (serverContent === editGuard.newContent) {
    outcome.state = EditGuardState.CONFIRMED
    outcome.content = serverContent
  } else if (serverContent === editGuard.oldContent) {
    outcome.state = EditGuardState.STALE
    outcome.content = editGuard.newContent
  } else {
    outcome.state = EditGuardState.NORMALIZED
    outcome.content = serverContent
  }
  return outcome
}

/**
 * 帖子详情的连续分页窗口管理器。
 *
 * 管理器始终只允许提交与当前窗口相邻的页面，使已加载内容保持为
 * `[loadedPageStart, loadedPageEnd]` 的连续区间。向前、向后预取共用按页缓存，
 * 缓存可以乱序到达，但只有紧邻窗口边界的页面才能提交到可见列表。
 * 修改窗口语义前必须先阅读 `docs/THREAD_DESIGN.md`。
 */
@Observed
export class ThreadPaginationManager extends PaginationManager {
  /** 当前连续窗口内的帖子列表。 */
  posts: PostInfo[] = []

  /** 与 posts 一一对应的所属页码。 */
  pageOfIndex: number[] = []

  /** 当前连续窗口的起始页。 */
  loadedPageStart: number = 1

  /** 当前连续窗口的结束页。 */
  loadedPageEnd: number = 1

  /** 已加载帖子的稳定标识集合。 */
  private loadedPidSet: Set<number> = new Set()

  /**
   * 重置分页窗口并推进会话代际，使此前的异步结果全部失效。
   */
  reset(): void {
    this.posts = []
    this.pageOfIndex = []
    this.loadedPidSet.clear()
    this.loadedPageStart = 1
    this.loadedPageEnd = 1
    this.currentPage = 1
    this.totalPages = 0
    this.hasMore = true
    this.clearPrefetchedPages()
    this.resetGeneration()
  }

  /**
   * 用单页内容建立新的连续窗口。
   *
   * @param newPosts - 页面帖子
   * @param page - 服务端确认的页码
   * @param totalPages - 服务端确认的总页数
   */
  replaceWith(newPosts: PostInfo[], page: number, totalPages: number): void {
    this.clearPrefetchedPages()
    this.loadedPidSet.clear()
    for (let i: number = 0; i < newPosts.length; i++) {
      this.loadedPidSet.add(newPosts[i].pid)
    }
    this.posts = newPosts
    this.pageOfIndex = newPosts.map((): number => page)
    this.loadedPageStart = page
    this.loadedPageEnd = page
    this.applyState(page, Math.max(page, totalPages))
  }

  /**
   * 返回窗口下一相邻页。
   *
   * @returns 下一页页码
   */
  getNextPage(): number {
    return this.loadedPageEnd + 1
  }

  /**
   * 返回窗口上一相邻页。
   *
   * @returns 上一页页码，不存在时为 0
   */
  getPreviousPage(): number {
    return Math.max(this.loadedPageStart - 1, 0)
  }

  /**
   * 判断窗口后方是否还有页面。
   *
   * @returns 是否可以向下加载
   */
  hasNextPage(): boolean {
    return this.loadedPageEnd < this.totalPages
  }

  /**
   * 判断窗口前方是否还有页面。
   *
   * @returns 是否可以向上加载
   */
  hasPreviousPage(): boolean {
    return this.loadedPageStart > 1
  }

  /**
   * 判断指定页是否已处于连续窗口中。
   *
   * @param page - 待判断页码
   * @returns 是否已经加载
   */
  isPageLoaded(page: number): boolean {
    return this.totalPages > 0 && page >= this.loadedPageStart && page <= this.loadedPageEnd
  }

  /**
   * 向窗口末尾提交相邻下一页，并按 pid 去重。
   *
   * @param rawPosts - 页面原始帖子
   * @param page - 页面页码
   * @param totalPages - 总页数
   * @returns 实际新增的帖子；非相邻页不会被提交
   */
  appendPosts(rawPosts: PostInfo[], page: number, totalPages: number): PostInfo[] {
    if (page !== this.getNextPage()) {
      return []
    }
    return this.extendTail(rawPosts, page, totalPages)
  }

  /**
   * 同步服务端总页数，保持当前窗口不变（滑页切回已驻留 pane 时使用）。
   *
   * 总页数只增不减：服务端临时返回更小的总页数时保留当前值，避免已加载窗口
   * 越过 totalPages 破坏 `1 <= S <= E <= totalPages` 不变量。
   *
   * @param totalPages - 服务端确认的总页数
   */
  updatePageCount(totalPages: number): void {
    this.applyState(this.loadedPageEnd, Math.max(this.totalPages, this.loadedPageEnd, totalPages))
  }

  private extendTail(rawPosts: PostInfo[], page: number, totalPages: number): PostInfo[] {
    const added: PostInfo[] = this.collectNewPosts(rawPosts)
    if (added.length > 0) {
      const combinedPosts: PostInfo[] = this.posts.concat(added)
      const combinedPages: number[] = this.pageOfIndex.concat(added.map((): number => page))
      this.posts = combinedPosts
      this.pageOfIndex = combinedPages
    }
    this.loadedPageEnd = page
    this.deletePrefetched(page)
    const stableTotalPages: number = Math.max(this.totalPages, totalPages, this.loadedPageEnd)
    this.applyState(this.loadedPageEnd, stableTotalPages)
    return added
  }

  /**
   * 向窗口开头提交相邻上一页，并按 pid 去重。
   *
   * @param rawPosts - 页面原始帖子
   * @param page - 页面页码
   * @param totalPages - 总页数
   * @returns 实际新增的帖子；非相邻页不会被提交
   */
  prependPosts(rawPosts: PostInfo[], page: number, totalPages: number): PostInfo[] {
    if (page !== this.getPreviousPage()) {
      return []
    }
    const added: PostInfo[] = this.collectNewPosts(rawPosts)
    if (added.length > 0) {
      const combinedPosts: PostInfo[] = added.concat(this.posts)
      const combinedPages: number[] = added.map((): number => page).concat(this.pageOfIndex)
      this.posts = combinedPosts
      this.pageOfIndex = combinedPages
    }
    this.loadedPageStart = page
    this.deletePrefetched(page)
    const stableTotalPages: number = Math.max(this.totalPages, totalPages, this.loadedPageEnd)
    this.applyState(this.loadedPageEnd, stableTotalPages)
    return added
  }

  /**
   * 缓存一页乱序到达的预取结果。
   *
   * @param page - 页码
   * @param posts - 页面帖子
   * @param totalPages - 总页数
   */
  setPrefetchedPage(page: number, posts: PostInfo[], totalPages: number): void {
    if (this.isPageLoaded(page)) {
      return
    }
    const items: object[] = []
    for (let i: number = 0; i < posts.length; i++) {
      items.push(posts[i])
    }
    this.setPrefetchedRaw(page, items, totalPages)
  }

  /**
   * 提交缓存中的相邻下一页。
   *
   * @returns 实际新增的帖子
   */
  commitPrefetchedNextPage(): PostInfo[] {
    const page: number = this.getNextPage()
    const holder = this.getPrefetchedRaw(page)
    if (holder === undefined) {
      return []
    }
    return this.appendPosts(this.toPosts(holder.items), page, holder.totalPages)
  }

  /**
   * 提交缓存中的相邻上一页。
   *
   * @returns 实际新增的帖子
   */
  commitPrefetchedPreviousPage(): PostInfo[] {
    const page: number = this.getPreviousPage()
    const holder = this.getPrefetchedRaw(page)
    if (holder === undefined) {
      return []
    }
    return this.prependPosts(this.toPosts(holder.items), page, holder.totalPages)
  }

  /**
   * 根据列表中心帖子索引计算当前显示页。
   *
   * @param centerIndex - 中心帖子的数组索引
   * @returns 对应页码
   */
  getDisplayPage(centerIndex: number): number {
    if (centerIndex >= 0 && centerIndex < this.pageOfIndex.length) {
      return this.pageOfIndex[centerIndex]
    }
    return this.loadedPageEnd
  }

  /**
   * 按 pid 查找帖子索引。
   *
   * @param pid - 帖子 pid
   * @returns 索引，未找到返回 -1
   */
  findPostIndex(pid: number): number {
    for (let i: number = 0; i < this.posts.length; i++) {
      if (this.posts[i].pid === pid) {
        return i
      }
    }
    return -1
  }

  /**
   * 给指定 pid 的帖子累加投票分数。
   *
   * @param pid - 帖子 pid
   * @param scoreDelta - score 增量
   * @param score2Delta - score_2 增量
   * @returns 被更新帖子的索引，未找到返回 -1
   */
  updateVoteScore(pid: number, scoreDelta: number, score2Delta: number): number {
    for (let i: number = 0; i < this.posts.length; i++) {
      if (this.posts[i].pid === pid) {
        this.posts[i].score += scoreDelta
        this.posts[i].score_2 += score2Delta
        return i
      }
    }
    return -1
  }

  /**
   * 用服务端一页的最新数据合并进当前窗口（回复/贴条/编辑后的静默刷新与主动刷新共用）。
   *
   * 与 REPLACE 不同：不 reset、不推进代际、不改变窗口起始，调用方因此必须
   * 自行校验请求代际后再提交。与 APPEND/PREPEND 相同：只有窗口内页或相邻
   * 下一页可以进入 posts，更远页只能等待预取缓存路径。
   *
   * 合并规则：
   * - page ∈ [S, E]：逐项按 pid 比对——已存在则替换内容并记录索引；内容变化
   *   时递增渲染版本号 uiRev（驱动 LazyForEach 键值变化重建该楼层），内容相同
   *   时保持 uiRev 不变（键值稳定、组件复用、无可见重建）。未存在的新 pid 仅当
   *   该页是"当前窗口末页且服务端总页数未增长"时追加到窗口末尾（新回复楼层落在
   *   末页末尾的场景），避免中间页异常新 pid 破坏页序。
   * - page === E + 1：整页追加（按 pid 去重），窗口推进到 E + 1。
   * - 其他页码：拒绝提交，仅同步 totalPages。
   *
   * 编辑保护（两个可选参数只针对被编辑楼层，传入 undefined 时不启用保护）：
   * - `protectedContent`（兼容旧调用/旧测试）：pid → 刚提交的新正文；服务端内容与该
   *   映射不符时保守按旧缓存跳过。仅用于无法提供旧正文时的降级语义。
   * - `editGuard`：同时携带编辑前旧正文与提交的新正文的三态保护，见
   *   {@link EditContentGuard}。服务端返回旧正文（缓存未失效）时跳过覆盖保留乐观
   *   正文；返回新正文时确认；返回既非旧也非新的正文（服务端归一化）时接受服务端
   *   内容。判定结果写入 {@link MergePageResult.editOutcome}，供调用方决定是否同步
   *   引用弹窗与清理编辑快照。
   *
   * totalPages 始终取 max(当前, 服务端, 窗口末页) 的稳定值。
   *
   * @param pagePosts - 服务端返回的一页帖子
   * @param page - 服务端确认的页码
   * @param totalPages - 服务端确认的总页数
   * @param protectedContent - 兼容旧调用的「pid → 新正文」映射（可选；无旧正文时不一致即跳过）
   * @param editGuard - 同时携带旧正文/新正文的编辑保护（可选，优先于 protectedContent）
   * @returns 需数据源原地更新（updateAt）的索引与需追加（appendAll）的帖子
   */
  mergePage(pagePosts: PostInfo[], page: number, totalPages: number,
    protectedContent?: Map<number, string>, editGuard?: EditContentGuard): MergePageResult {
    const result: MergePageResult = new MergePageResult()
    if (page < this.loadedPageStart || page > this.loadedPageEnd + 1) {
      this.applyState(this.loadedPageEnd, Math.max(this.totalPages, totalPages, this.loadedPageEnd))
      return result
    }
    if (page === this.loadedPageEnd + 1) {
      // 服务端已翻页：整页追加相邻新页（新回复楼层所在页）
      const added: PostInfo[] = this.collectNewPosts(pagePosts)
      if (added.length > 0) {
        const combinedPosts: PostInfo[] = this.posts.concat(added)
        const combinedPages: number[] = this.pageOfIndex.concat(added.map((): number => page))
        this.posts = combinedPosts
        this.pageOfIndex = combinedPages
      }
      this.loadedPageEnd = page
      // 该页若已在预取缓存中，提交后清除，与 appendPosts 的提交语义一致
      this.deletePrefetched(page)
      result.appendedPosts = added
    } else {
      // 窗口内页：按 pid 原地更新；末页且服务端未翻页时新 pid 追加到窗口末尾
      const isLastPage: boolean = page === this.loadedPageEnd && totalPages <= page
      for (let i: number = 0; i < pagePosts.length; i++) {
        const fresh: PostInfo = pagePosts[i]
        const idx: number = this.findPostIndex(fresh.pid)
        if (idx >= 0) {
          const guardState: number = this.judgeEditGuard(fresh, protectedContent, editGuard, result)
          if (guardState === EditGuardState.STALE) {
            // 服务端返回编辑前旧正文（read.php 缓存未失效）：保留本地乐观更新结果，
            // 不覆盖、不记录、不推进版本号；归一化正文则由 judgeEditGuard 判为可接受
            continue
          }
          const current: PostInfo = this.posts[idx]
          // 内容变化才递增 uiRev 触发 LazyForEach 键值变化重建；内容相同仅替换
          // 对象并保持 uiRev（updatedIndices 语义不变，但键值稳定则组件不重建）
          fresh.uiRev = current.content === fresh.content ? current.uiRev : current.uiRev + 1
          this.posts[idx] = fresh
          result.updatedIndices.push(idx)
        } else if (isLastPage) {
          this.posts.push(fresh)
          this.pageOfIndex.push(page)
          this.loadedPidSet.add(fresh.pid)
          result.appendedPosts.push(fresh)
        }
      }
    }
    this.applyState(this.loadedPageEnd, Math.max(this.totalPages, totalPages, this.loadedPageEnd))
    return result
  }

  /**
   * 判定服务端返回的一楼是否受编辑保护及应接受还是跳过。
   *
   * 判定结果同时写入 `result.editOutcome`（仅当本楼命中保护时）：
   * `editGuard` 同时提供旧正文/新正文时按三态判定；仅提供旧 `protectedContent`
   * 映射时保持「不一致即旧缓存」的保守语义。
   *
   * @param fresh - 服务端返回的楼层
   * @param protectedContent - 旧调用的「pid → 新正文」映射
   * @param editGuard - 三态编辑保护
   * @param result - 合并结果（写入 editOutcome）
   * @returns 判定状态；未命中保护时返回 CONFIRMED（正常接受）
   */
  private judgeEditGuard(fresh: PostInfo, protectedContent: Map<number, string> | undefined,
    editGuard: EditContentGuard | undefined, result: MergePageResult): number {
    if (editGuard !== undefined && editGuard.pid === fresh.pid) {
      const outcome: EditGuardOutcome = judgeEditGuardContent(fresh.content, editGuard)
      result.editOutcome = outcome
      return outcome.state
    }
    if (protectedContent !== undefined) {
      const legacyNew: string | undefined = protectedContent.get(fresh.pid)
      if (legacyNew !== undefined) {
        const outcome: EditGuardOutcome = new EditGuardOutcome()
        outcome.pid = fresh.pid
        if (fresh.content === legacyNew) {
          outcome.state = EditGuardState.CONFIRMED
          outcome.content = fresh.content
        } else {
          outcome.state = EditGuardState.STALE
          outcome.content = legacyNew
        }
        result.editOutcome = outcome
        return outcome.state
      }
    }
    return EditGuardState.CONFIRMED
  }

  /**
   * 从页面结果中筛出尚未加载的帖子，并登记稳定标识。
   *
   * @param rawPosts - 页面原始帖子
   * @returns 去重后的帖子
   */
  private collectNewPosts(rawPosts: PostInfo[]): PostInfo[] {
    const added: PostInfo[] = []
    for (let i: number = 0; i < rawPosts.length; i++) {
      const post: PostInfo = rawPosts[i]
      if (!this.loadedPidSet.has(post.pid)) {
        added.push(post)
        this.loadedPidSet.add(post.pid)
      }
    }
    return added
  }

  /**
   * 将基类缓存中的对象数组恢复为帖子数组。
   *
   * @param items - 基类缓存条目
   * @returns 帖子数组
   */
  private toPosts(items: object[]): PostInfo[] {
    const posts: PostInfo[] = []
    for (let i: number = 0; i < items.length; i++) {
      posts.push(items[i] as PostInfo)
    }
    return posts
  }
}

/**
 * mergePage 的提交结果：需数据源原地更新（updateAt）的索引与需追加（appendAll）的帖子。
 */
export class MergePageResult {
  /** 窗口内被替换内容的下标（与 pageOfIndex 语义一致，均为零基帖子索引）。 */
  updatedIndices: number[] = []

  /** 追加到窗口末尾的新帖子（末页新楼层或整页相邻新页）。 */
  appendedPosts: PostInfo[] = []

  /** 编辑保护楼层的判定结果；本页未命中被编辑楼层或未启用保护时为 null。 */
  editOutcome: EditGuardOutcome | null = null
}

/**
 * REPLACE 整页替换应用三态编辑保护的输出。
 */
export class ReplaceEditGuardResult {
  /**
   * 应用保护后的页面帖子数组：旧缓存命中时为目标楼层替换乐观副本后的新数组，
   * 其余情况沿用入参数组（不复制）。
   */
  posts: PostInfo[] = []

  /** 被编辑楼层的判定结果；页面不含被编辑楼层或未启用保护时为 null（快照继续跨页等待）。 */
  outcome: EditGuardOutcome | null = null

  /** 实际生效的被编辑楼层：旧缓存为写入提交正文的克隆对象，确认/归一化为服务端对象；未命中为 null。 */
  effectivePost: PostInfo | null = null
}

/**
 * 在 REPLACE 整页替换前应用编辑保护（窗口外编辑跨页进入目标页时使用）。
 *
 * 与 `mergePage` 共用 {@link judgeEditGuardContent} 的三态判定：
 * - 页面不含被编辑 pid：原样返回入参与 posts（outcome 为 null），调用方必须保留编辑
 *   快照继续等待目标页，不得据此清理快照；
 * - 旧缓存（STALE）：克隆命中楼层并写入提交正文，返回替换后的新数组，页面窗口与
 *   数据源显示乐观正文；入参数组与对象均不被修改，不污染共享对象；
 * - 确认（CONFIRMED）/归一化（NORMALIZED）：沿用服务端对象，outcome.content 为实际
 *   生效正文，调用方据此同步仍打开的引用弹窗并清理快照。
 *
 * @param posts - 服务端返回的一页帖子
 * @param editGuard - 三态编辑保护；没有待确认编辑时传 undefined
 * @returns 应用保护后的帖子数组、判定结果与实际生效楼层
 */
export function applyReplaceEditGuard(posts: PostInfo[], editGuard?: EditContentGuard): ReplaceEditGuardResult {
  const result: ReplaceEditGuardResult = new ReplaceEditGuardResult()
  result.posts = posts
  if (editGuard === undefined) {
    return result
  }
  for (let i: number = 0; i < posts.length; i++) {
    const source: PostInfo = posts[i]
    if (source.pid !== editGuard.pid) {
      continue
    }
    const outcome: EditGuardOutcome = judgeEditGuardContent(source.content, editGuard)
    let effective: PostInfo = source
    if (outcome.state === EditGuardState.STALE) {
      const optimistic: PostInfo = clonePost(source)
      optimistic.content = editGuard.newContent
      const replaced: PostInfo[] = posts.slice()
      replaced[i] = optimistic
      result.posts = replaced
      effective = optimistic
    }
    result.outcome = outcome
    result.effectivePost = effective
    return result
  }
  return result
}

/**
 * 浅拷贝一个楼层对象（REPLACE 编辑保护命中旧缓存时使用，避免改写服务端共享对象）。
 *
 * @param source - 源对象
 * @returns 新对象（字段引用与源一致，仅 `content` 由调用方覆盖）
 */
function clonePost(source: PostInfo): PostInfo {
  const copy: PostInfo = new PostInfo()
  copy.tid = source.tid
  copy.pid = source.pid
  copy.uiRev = source.uiRev
  copy.lou = source.lou
  copy.authorid = source.authorid
  copy.author = source.author
  copy.authorKey = source.authorKey
  copy.subject = source.subject
  copy.content = source.content
  copy.vote = source.vote
  copy.postdate = source.postdate
  copy.postdatetimestamp = source.postdatetimestamp
  copy.level = source.level
  copy.yz = source.yz
  copy.avatar = source.avatar
  copy.signature = source.signature
  copy.attachs = source.attachs
  copy.comments = source.comments
  copy.hotReplies = source.hotReplies
  copy.fromClient = source.fromClient
  copy.from_client_model = source.from_client_model
  copy.isanonymous = source.isanonymous
  copy.alterinfo = source.alterinfo
  copy.score = source.score
  copy.score_2 = source.score_2
  copy.replyTo = source.replyTo
  copy.isInBlackList = source.isInBlackList
  copy.userNote = source.userNote
  copy.isMuted = source.isMuted
  copy.reputation = source.reputation
  copy.memberGroup = source.memberGroup
  copy.postCount = source.postCount
  copy.muteTime = source.muteTime
  return copy
}

/** 刷新触发来源。 */
export class ThreadRefreshTrigger {
  /** 列表顶部下拉。 */
  static readonly TOP: number = 1
  /** 列表底部下拉（仅窗口覆盖服务端末页时允许）。 */
  static readonly BOTTOM: number = 2
  /** 底部刷新按钮。 */
  static readonly BUTTON: number = 3
}

/** 一次刷新请求的目标页与窗口扩展策略。 */
export class ThreadRefreshPlan {
  /** 触发来源（见 {@link ThreadRefreshTrigger}）。 */
  trigger: number = ThreadRefreshTrigger.TOP

  /** 需要请求并合并的页（从该页开始）。 */
  page: number = 1

  /** 是否允许把服务端新增的后续页追加进当前连续窗口（仅无缝模式末页刷新）。 */
  extendTail: boolean = false
}

/**
 * 根据触发来源与当前窗口状态解析刷新范围。
 *
 * 规则：
 * - 顶部下拉：始终刷新当前连续窗口的起始页 `loadedPageStart`，不追加后续新页，
 *   保证原地刷新且不把用户带向末尾；传统单页模式下即当前页。
 * - 底部下拉：刷新窗口末页（调用方保证此时窗口覆盖服务端末页）；仅无缝模式把
 *   服务端新增的后续页追加进连续窗口。
 * - 刷新按钮：当前可见页是服务端末页时等价于末页刷新；否则只原地刷新可见页
 *   `displayPage`，不推进窗口、不追加新页。
 * - 滑页 / 传统翻页（`continuousWindow=false`）任何刷新都不得把新页追加进当前窗口；
 *   新增页交给独立 pane 的 warm/prepare。
 *
 * @param trigger - 触发来源（见 `ThreadRefreshTrigger`）
 * @param loadedPageStart - 连续窗口起始页
 * @param loadedPageEnd - 连续窗口结束页
 * @param displayPage - 当前可见页
 * @param totalPages - 服务端总页数
 * @param continuousWindow - 是否为无缝连续窗口模式
 * @returns 刷新计划
 */
export function resolveRefreshPlan(trigger: number, loadedPageStart: number, loadedPageEnd: number,
  displayPage: number, totalPages: number, continuousWindow: boolean): ThreadRefreshPlan {
  const plan: ThreadRefreshPlan = new ThreadRefreshPlan()
  plan.trigger = trigger
  const safeStart: number = Math.max(1, loadedPageStart)
  const safeEnd: number = Math.max(safeStart, loadedPageEnd)
  const safeDisplay: number = Math.max(1, displayPage)
  if (trigger === ThreadRefreshTrigger.TOP) {
    plan.page = safeStart
    plan.extendTail = false
    return plan
  }
  if (trigger === ThreadRefreshTrigger.BOTTOM) {
    plan.page = safeEnd
    plan.extendTail = continuousWindow
    return plan
  }
  /* 刷新按钮（未知来源按按钮语义保守退化）：按当前可见页与末页语义决定 */
  if (safeDisplay >= Math.max(safeEnd, totalPages)) {
    plan.page = safeEnd
    plan.extendTail = continuousWindow
  } else {
    plan.page = safeDisplay
    plan.extendTail = false
  }
  return plan
}
