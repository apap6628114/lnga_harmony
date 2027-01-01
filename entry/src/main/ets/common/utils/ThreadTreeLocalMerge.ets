/**
 * 递进树「单页局部合并」纯逻辑（无 UI / 无网络，可直接单测）。
 *
 * 用途：回复/编辑成功后**只抓一页**服务端数据，把这页楼层合并进当前全量楼层，
 * 由页面重建树并做增量通知。新楼层完全来自服务端：不估算楼号、不构造正文、
 * 不依赖提交响应的 `pid` 之外任何信息。
 *
 * 合并语义（与列表页 `ThreadPaginationManager.mergePage` 同源，但更严格）：
 * 1. 同 pid：以服务端对象替换，并**递增楼层内容版本 `uiRev`**（克隆后写，不改入参）；
 *    编辑保护同时识别编辑前旧正文与提交的新正文（与列表页 `mergePage` 同源三态）：
 *    服务端返回旧正文（read.php/CDN 缓存未失效）时保留本地乐观正文；返回新正文时
 *    确认；返回既非旧也非新的正文（服务端归一化）时接受服务端内容；
 * 2. 新 pid：追加到末尾（树的父子关系由 `buildThreadTree` 按引用重建，
 *    追加顺序不影响正确性）；
 * 3. **不删除、不移动、不改顺序**——树页的行 diff 只支持「新序列是旧序列的超序列」，
 *    任何删除/重排都会退化为整表 RELOAD 并让视口跳一下。
 */

import { PostInfo } from '../../model/PostInfo'

/** 编辑正文保护判定状态（与列表页 `EditGuardState` 同源语义）。 */
export class TreeEditGuardState {
  /** 服务端仍是编辑前旧正文（缓存未失效）：保留本地乐观正文。 */
  static readonly STALE: number = 1
  /** 服务端返回归一化后的新正文（既非旧正文也非提交正文）：接受服务端内容。 */
  static readonly NORMALIZED: number = 2
  /** 服务端返回与提交正文一致：正常确认。 */
  static readonly CONFIRMED: number = 3
}

/** 一次编辑正文保护的判定结果。 */
export class TreeEditGuardOutcome {
  /** 被编辑楼层 pid（主楼在 HTML 通道可能为 0）。 */
  pid: number = 0
  /** 判定状态，见 {@link TreeEditGuardState}。 */
  state: number = TreeEditGuardState.CONFIRMED
  /** 判定后生效的正文：旧缓存为提交正文，确认/归一化为服务端正文。 */
  content: string = ''
}

/** 整帖楼层数组应用编辑保护的结果。 */
export class TreeEditGuardResult {
  /** 应用保护后的楼层数组（只替换被编辑楼层，其余沿用原对象）。 */
  posts: PostInfo[] = []
  /** 判定结果；被编辑楼层不在楼层数组中时为 null。 */
  outcome: TreeEditGuardOutcome | null = null
}

/**
 * 判定服务端正文属于旧缓存、确认还是服务端归一化。
 *
 * @param serverContent - 服务端返回正文
 * @param guardContent - 提交的新正文
 * @param guardOldContent - 编辑前旧正文；未提供时保持历史「只要不等于提交正文就按旧缓存保护」语义
 * @returns 判定状态，见 {@link TreeEditGuardState}
 */
function judgeTreeEditContent(serverContent: string, guardContent: string,
  guardOldContent?: string): number {
  if (serverContent === guardContent) {
    return TreeEditGuardState.CONFIRMED
  }
  if (guardOldContent === undefined) {
    return TreeEditGuardState.STALE
  }
  if (serverContent === guardOldContent) {
    return TreeEditGuardState.STALE
  }
  return TreeEditGuardState.NORMALIZED
}

/** 一次单页合并的结果。 */
export class LocalMergeResult {
  /** 合并后的全量楼层（新数组，不修改入参数组本身） */
  posts: PostInfo[] = []

  /** 本次新增的楼层 pid（按服务端页内顺序） */
  addedPids: number[] = []

  /** 被服务端对象替换的楼层 pid（内容可能变化） */
  replacedPids: number[] = []

  /** 编辑保护楼层的判定结果；未启用保护或页内未命中被编辑楼层时为 null。 */
  guardOutcome: TreeEditGuardOutcome | null = null

  /**
   * 目标楼层是否在本次合并里（新增或替换）。
   *
   * @param pid - 目标楼层 pid
   * @returns 命中时为 true
   */
  contains(pid: number): boolean {
    for (let i: number = 0; i < this.addedPids.length; i++) {
      if (this.addedPids[i] === pid) {
        return true
      }
    }
    for (let i: number = 0; i < this.replacedPids.length; i++) {
      if (this.replacedPids[i] === pid) {
        return true
      }
    }
    return false
  }
}

/**
 * 把一页服务端楼层合并进当前全量楼层。
 *
 * 幂等：同一页重复合并不会产生重复楼层（按 pid 去重，页内重复只取第一条）。
 *
 * @param current - 当前全量楼层
 * @param pagePosts - 该页服务端楼层
 * @param guardPid - 需要正文保护的楼层 pid（编辑场景；主楼在 HTML 通道可能为 `0`）
 * @param guardContent - 刚提交的正文（已按 NGA content 约定把换行归一化为 `<br/>`）
 * @param guardOldContent - 编辑前旧正文（用于区分旧缓存与服务端归一化）；
 *   未传时旧语义生效：仅 `guardPid > 0` 可启用保护，且服务端正文只要不等于提交正文
 *   就按旧缓存保留本地正文。传入字符串（可为空串）即启用三态保护，主楼 pid=0 同样生效
 * @returns 合并结果（新数组，`current` 与 `pagePosts` 均不被修改）
 */
export function mergeTreePage(current: PostInfo[], pagePosts: PostInfo[],
  guardPid: number, guardContent: string, guardOldContent?: string): LocalMergeResult {
  const result: LocalMergeResult = new LocalMergeResult()
  const merged: PostInfo[] = []
  const indexByPid: Map<number, number> = new Map<number, number>()
  for (let i: number = 0; i < current.length; i++) {
    const post: PostInfo = current[i]
    if (indexByPid.has(post.pid)) {
      continue
    }
    indexByPid.set(post.pid, merged.length)
    merged.push(post)
  }
  const seen: Set<number> = new Set<number>()
  for (let i: number = 0; i < pagePosts.length; i++) {
    const source: PostInfo = pagePosts[i]
    if (seen.has(source.pid)) {
      continue
    }
    seen.add(source.pid)
    let fresh: PostInfo = source
    const guardActive: boolean = source.pid === guardPid &&
      (guardPid > 0 || guardOldContent !== undefined)
    if (guardActive) {
      const state: number = judgeTreeEditContent(source.content, guardContent, guardOldContent)
      if (state === TreeEditGuardState.STALE) {
        /**
         * 服务端返回的仍是编辑前旧正文：整楼保留本地已有对象（乐观正文与本地
         * 分数/投票等状态都不被旧缓存覆盖，否则「编辑成功」会被 read.php/CDN
         * 的旧缓存静默回退）；本地尚无该楼时才回退为克隆服务端对象并写入提交正文。
         * 一律克隆后再改，保证调用方传入的服务端对象不被篡改。
         */
        const localIndex: number | undefined = indexByPid.get(source.pid)
        fresh = localIndex !== undefined ? clonePost(merged[localIndex]) : clonePost(source)
        fresh.content = guardContent
      }
      const outcome: TreeEditGuardOutcome = new TreeEditGuardOutcome()
      outcome.pid = guardPid
      outcome.state = state
      outcome.content = fresh.content
      result.guardOutcome = outcome
    }
    const existingIndex: number | undefined = indexByPid.get(fresh.pid)
    if (existingIndex === undefined) {
      indexByPid.set(fresh.pid, merged.length)
      merged.push(fresh)
      result.addedPids.push(fresh.pid)
      continue
    }
    /**
     * 同 pid 替换时递增楼层内容版本：页面行键依赖 `post.uiRev` 判定「这一行的
     * 可见内容变了」，评论数 / 楼层标题 / 附件这类不在正文里的字段也才能刷新。
     * 克隆后再写，保证入参 `pagePosts` 不被篡改（与本函数的入参契约一致）。
     */
    const previousPost: PostInfo = merged[existingIndex]
    const replaced: PostInfo = clonePost(fresh)
    replaced.uiRev = previousPost.uiRev + 1
    merged[existingIndex] = replaced
    result.replacedPids.push(fresh.pid)
  }
  result.posts = merged
  return result
}

/**
 * 在整帖楼层数组上应用编辑保护（整帖重抓回退路径用）。
 *
 * 与 {@link mergeTreePage} 使用同一三态判定：只替换被编辑楼层（旧缓存时克隆并改写为
 * 提交正文，确认/归一化时沿用服务端对象），其余楼层原样保留、不改顺序。入参数组与
 * 对象均不被修改。
 *
 * @param posts - 整帖楼层（服务端抓取结果）
 * @param guardPid - 被编辑楼层 pid（主楼可能为 0）
 * @param guardContent - 提交的新正文
 * @param guardOldContent - 编辑前旧正文
 * @returns 应用保护后的楼层数组与判定结果
 */
export function applyTreeEditGuard(posts: PostInfo[], guardPid: number, guardContent: string,
  guardOldContent: string): TreeEditGuardResult {
  const result: TreeEditGuardResult = new TreeEditGuardResult()
  const next: PostInfo[] = []
  for (let i: number = 0; i < posts.length; i++) {
    const source: PostInfo = posts[i]
    if (source.pid === guardPid && result.outcome === null) {
      const state: number = judgeTreeEditContent(source.content, guardContent, guardOldContent)
      let applied: PostInfo = source
      if (state === TreeEditGuardState.STALE) {
        applied = clonePost(source)
        applied.content = guardContent
      }
      const outcome: TreeEditGuardOutcome = new TreeEditGuardOutcome()
      outcome.pid = guardPid
      outcome.state = state
      outcome.content = applied.content
      result.outcome = outcome
      next.push(applied)
    } else {
      next.push(source)
    }
  }
  result.posts = next
  return result
}

/**
 * 浅拷贝一个楼层对象（用于正文保护时避免改写服务端返回对象）。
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

/** 「补页结果能否合并」的判定结果。 */
export class MergePageDecision {
  /** 是否允许合并 */
  accept: boolean = false

  /** 合并使用的页号（`accept` 为 false 时为 0） */
  pageNo: number = 0

  /** 拒绝原因（日志/诊断用） */
  reason: string = ''
}

/**
 * 判定「补页结果」能否安全合并（页号 / 水位一致性）。
 *
 * 树页的 `allPosts` 必须是**按页连续的前缀**，所以补页只允许覆盖「已提交页 + 1」这一页：
 * - **回复**抓末页：末页页码只能是 `committedPages`（帖没涨页）或 `committedPages + 1`
 *   （刚好翻页）。跨更多页说明中间页从未加载，合并会留下页码空洞，后续
 *   `decideTargetState` 会把被跳过页的楼层误判成「不存在」；末页页码小于已加载页数
 *   则说明分页结构已变（删页 / 服务端回退成第 1 页），同样不可信；
 * - **编辑**抓指定页：服务端自报页码必须与请求页一致。`__PAGE` 缺失时
 *   `fillThreadResult` 会保留默认值 1，不校验就会把整页楼层写进错误的 `pageByPid`，
 *   之后每次编辑都会抓到错误的页。
 *
 * @param isEdit - 是否编辑（false 表示回复）
 * @param requestedPage - 请求页（回复为 `'e'`；编辑为页码数字串）
 * @param resolvedPage - 服务端自报页码（`ThreadResult.pagination.page`）
 * @param committedPages - 合并前已提交页数
 * @returns 判定结果
 */
export function resolveMergePage(isEdit: boolean, requestedPage: string, resolvedPage: number,
  committedPages: number): MergePageDecision {
  const decision: MergePageDecision = new MergePageDecision()
  if (resolvedPage <= 0) {
    decision.reason = '服务端未返回页码'
    return decision
  }
  if (isEdit) {
    const requested: number = parseInt(requestedPage, 10)
    if (!Number.isFinite(requested) || requested <= 0) {
      decision.reason = '请求页无效'
      return decision
    }
    if (resolvedPage !== requested) {
      decision.reason = '页号错位 ' + requestedPage + ' -> ' + String(resolvedPage)
      return decision
    }
    decision.accept = true
    decision.pageNo = resolvedPage
    return decision
  }
  if (resolvedPage < committedPages) {
    decision.reason = '末页页码小于已加载页数'
    return decision
  }
  if (resolvedPage > committedPages + 1) {
    decision.reason = '跨页缺口 ' + String(committedPages) + ' -> ' + String(resolvedPage)
    return decision
  }
  decision.accept = true
  decision.pageNo = resolvedPage
  return decision
}
