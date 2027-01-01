/**
 * 主题列表「被动保留刷新」的纯策略与调度状态机。
 *
 * 被动保留刷新由收藏关系变更触发：服务端第一页已变化，但用户可能正在阅读已加载的多页窗口。
 * 本文件把两类容易出错、又必须可单测的决策从组件中抽出：
 * 1. {@link mergePreservedTopicWindow}：合并「最新首屏 + 旧已加载窗口」后，按实际覆盖的
 *    完整服务端页数重新对齐 currentPage，避免取消/新增收藏改变窗口长度后页边界漂移而跳帖；
 * 2. {@link TopicPassiveRefreshCoordinator}：记录待处理的收藏 mutation 版本，只在 Page1 加载
 *    真正完成（未被新代际顶掉）时结算版本；被用户翻页/主动刷新打断时保留 pending，待当前
 *    加载生命周期结束后重试，避免响应被静默丢弃后永不重试。
 */

/** 主题列表服务端分页大小（服务端每页 20 条）。 */
export const TOPIC_LIST_PAGE_SIZE: number = 20

/** 被动保留合并后的列表与重新对齐的分页状态。 */
export class TopicPreserveMergeResult {
  /** 合并去重后的已加载窗口。 */
  threads: object[] = []
  /** 重新对齐后的当前页码（1 基，且不超过 totalPages）。 */
  currentPage: number = 1
  /** 服务端返回的总页数（负值按 0 处理）。 */
  totalPages: number = 0
  /** 对齐后的当前页是否仍有后续页可加载。 */
  hasMore: boolean = false
}

/**
 * 读取主题条目的 tid 字符串（缺失时为空串）。
 *
 * @param item - 主题条目
 * @returns 主题 ID
 */
function topicIdOf(item: object): string {
  return String((item as Record<string, Object>)['tid'] ?? '')
}

/**
 * 计算被动保留合并后的当前页：不得超过合并列表实际覆盖的完整服务端页数。
 *
 * 公式：totalPages <= 1 时固定为 1；否则取 floor(mergedLength / pageSize)，再 clamp 到
 * [1, totalPages]。列表尾部不足一整页时保守回退一页，让下一次加载重新拉取该页并补齐
 * （不会跳过条目，也不会重复显示：appendWith 按 tid 去重）。
 *
 * @param mergedLength - 合并去重（并截断到服务端总页数上限）后的列表长度
 * @param totalPages - 服务端返回的总页数
 * @param pageSize - 服务端每页条数（默认 {@link TOPIC_LIST_PAGE_SIZE}）
 * @returns 对齐后的页码（1 基）
 */
export function alignPreservedCurrentPage(mergedLength: number, totalPages: number,
  pageSize: number = TOPIC_LIST_PAGE_SIZE): number {
  const safePageSize: number = pageSize > 0 ? pageSize : TOPIC_LIST_PAGE_SIZE
  const safeTotalPages: number = totalPages > 0 ? totalPages : 0
  if (safeTotalPages <= 1) {
    return 1
  }
  const fullPages: number = mergedLength > 0 ? Math.floor(mergedLength / safePageSize) : 0
  const aligned: number = fullPages > safeTotalPages ? safeTotalPages : fullPages
  return aligned < 1 ? 1 : aligned
}

/**
 * 合并「被动保留刷新」返回的最新第一页与旧已加载窗口，并重新对齐页边界。
 *
 * 策略（优先不打断阅读）：
 * - 首屏整体采用服务端最新第一页（仅取前 pageSize 条并去掉重复 tid）；
 * - 旧窗口中所有未出现在最新第一页里的已加载条目按原顺序保留（包括旧第一页被新主题
 *   挤到后续页的条目），剔除与最新第一页重复的 tid，避免出现已加载项断档；
 * - 被动刷新由本地单条收藏关系变更触发：removedTopicIds 中的旧条目不再保留（无论它在
 *   旧窗口第几页），避免取消收藏后仍残留在后续页；状态未知的条目不传入，保守保留；
 * - 旧窗口可能比服务端当前 totalPages 覆盖的页数更多（totalPages 收缩）：列表截断到
 *   totalPages * pageSize，保证 currentPage 与列表长度都不越界；
 * - 对齐后的 currentPage 只按完整服务端页数计算：已加载窗口原本覆盖 currentPage 个完整页时，
 *   取消一条后窗口长度变为 currentPage * pageSize - 1，页码会回退一页，下一次加载重新拉取
 *   该页并补齐尾部；
 *   新增收藏使窗口变长时页码按新长度向上对齐，下一次按新页号加载且按 tid 去重不重复。
 * - totalPages <= 1（含 0 / 空页）时服务端已无后续页：只保留去重后的最新首屏，
 *   currentPage=1、hasMore=false。
 *
 * @param firstPage - 服务端最新第一页
 * @param existing - 当前已加载的多页窗口（旧列表）
 * @param removedTopicIds - 本地已确认移出当前收藏夹的主题 ID
 * @param totalPages - 服务端返回的总页数
 * @param pageSize - 服务端每页条数（默认 {@link TOPIC_LIST_PAGE_SIZE}）
 * @returns 合并后的列表与对齐后的分页状态
 */
export function mergePreservedTopicWindow(firstPage: object[], existing: object[],
  removedTopicIds: string[], totalPages: number,
  pageSize: number = TOPIC_LIST_PAGE_SIZE): TopicPreserveMergeResult {
  const safePageSize: number = pageSize > 0 ? pageSize : TOPIC_LIST_PAGE_SIZE
  const safeTotalPages: number = totalPages > 0 ? totalPages : 0
  const result: TopicPreserveMergeResult = new TopicPreserveMergeResult()
  result.totalPages = safeTotalPages
  const merged: object[] = []
  const seen: Set<string> = new Set()
  const firstLimit: number = firstPage.length > safePageSize ? safePageSize : firstPage.length
  for (let i = 0; i < firstLimit; i++) {
    const item: object = firstPage[i]
    const tid: string = topicIdOf(item)
    if (tid.length > 0) {
      if (seen.has(tid)) {
        continue
      }
      seen.add(tid)
    }
    merged.push(item)
  }
  if (safeTotalPages <= 1) {
    result.threads = merged
    result.currentPage = 1
    result.hasMore = false
    return result
  }
  const removed: Set<string> = new Set<string>(removedTopicIds)
  for (let i = 0; i < existing.length; i++) {
    const item: object = existing[i]
    const tid: string = topicIdOf(item)
    if (tid.length > 0) {
      if (seen.has(tid) || removed.has(tid)) {
        continue
      }
      seen.add(tid)
    }
    merged.push(item)
  }
  const maxItems: number = safeTotalPages * safePageSize
  const threads: object[] = merged.length > maxItems ? merged.slice(0, maxItems) : merged
  result.threads = threads
  result.currentPage = alignPreservedCurrentPage(threads.length, safeTotalPages, safePageSize)
  result.hasMore = result.currentPage < safeTotalPages
  return result
}

/** 单次列表加载在被动刷新调度中的凭证。 */
export class TopicPassiveLoadTicket {
  /** 加载序号：只有最新序号的生命周期结束才触发重试。 */
  sequence: number = 0
  /** 本次 Page1 加载开始时已观测到的待处理 mutation 版本（非 Page1 恒为 0）。 */
  pendingSnapshot: number = 0
}

/**
 * 被动保留刷新的版本与加载生命周期协调器（纯状态机，不发起网络请求）。
 *
 * 语义：
 * - handledVersion 表示已经结算的版本：Page1 加载成功应用，或加载最终失败收尾（失败也结算，
 *   避免网络持续失败时在加载结束回调里无限自动重试；下一次收藏变更或用户主动刷新可恢复）；
 * - pendingVersion 表示已观测但尚未结算的最高版本；多次收藏变更会合并为最高版本；
 * - 任一 loadTopics 开始都会 beginLoad(page)，结束都会 completeLoad(ticket, settled)：
 *   - Page1 加载开始时快照 pendingVersion，只有最新一次加载且未被新代际取代（settled=true）
 *     时，完成回调才把它结算为 handledVersion；
 *   - 被动保留刷新被用户翻页 / 主动刷新推进代际顶掉时，旧凭证结算失败（settled=false），
 *     pending 保留；最新加载结束时 completeLoad 返回 true，调用方据此重跑后台保留刷新；
 *   - 用户主动刷新若在观测到 pending 之后才发起，其 Page1 响应已包含服务端变更，会在完成时
 *     直接结算快照版本，不会多打一次后台请求；若它早于变更发起，则快照为旧版本，完成后仍会
 *     按 pending 补跑后台刷新；
 *   - loadInFlight 覆盖所有列表加载（含不占 isLoading/busyEdge 的后台保留刷新），保证同一时刻
 *     只有最新加载生命周期结束时触发一次重试，不会重入或死循环。
 */
export class TopicPassiveRefreshCoordinator {
  /** 已结算的收藏 mutation 版本。 */
  private handledVersion: number = 0
  /** 已观测但尚未结算的最高版本（0 表示无待处理）。 */
  private pendingVersion: number = 0
  /** 最新一次列表加载的序号。 */
  private activeLoadSequence: number = 0
  /** 当前是否有列表加载在途（含后台保留刷新与用户翻页/刷新）。 */
  private loadInFlight: boolean = false

  /**
   * 重置调度状态（进入面板 / 切换板块 / 离开面板），使旧加载凭证失效。
   *
   * @param handledVersion - 新的已结算版本基线（不触发刷新）
   */
  reset(handledVersion: number = 0): void {
    this.handledVersion = handledVersion > 0 ? handledVersion : 0
    this.pendingVersion = 0
    this.activeLoadSequence += 1
    this.loadInFlight = false
  }

  /**
   * 观察收藏 mutation 版本；只有出现更高的未结算版本时才登记并返回 true。
   *
   * @param version - 当前收藏夹 mutation 版本
   * @returns 是否登记了新的待处理版本
   */
  observe(version: number): boolean {
    if (version <= this.handledVersion) {
      return false
    }
    if (version <= this.pendingVersion) {
      return false
    }
    this.pendingVersion = version
    return true
  }

  /**
   * 获取当前可启动的被动保留刷新版本。
   *
   * @returns 待处理版本号；无待处理或已有加载在途时返回 0
   */
  nextPassiveVersion(): number {
    if (this.pendingVersion <= this.handledVersion) {
      this.pendingVersion = 0
      return 0
    }
    if (this.loadInFlight) {
      return 0
    }
    return this.pendingVersion
  }

  /**
   * 记录一次列表加载开始；Page1 加载会快照当前待处理版本，Page>1 不快照。
   *
   * @param page - 目标页码（1 基）
   * @returns 本次加载凭证
   */
  beginLoad(page: number): TopicPassiveLoadTicket {
    this.activeLoadSequence += 1
    this.loadInFlight = true
    const ticket: TopicPassiveLoadTicket = new TopicPassiveLoadTicket()
    ticket.sequence = this.activeLoadSequence
    ticket.pendingSnapshot = page === 1 ? this.pendingVersion : 0
    return ticket
  }

  /**
   * 记录一次列表加载生命周期结束。
   *
   * @param ticket - beginLoad 返回的凭证
   * @param settled - 是否为未被新代际取代的 Page1 完成（成功或最终失败均算完成）
   * @returns 最新加载结束后是否仍有待重跑的被动保留刷新
   */
  completeLoad(ticket: TopicPassiveLoadTicket, settled: boolean): boolean {
    const isLatest: boolean = ticket.sequence === this.activeLoadSequence
    if (isLatest) {
      this.loadInFlight = false
      if (settled && ticket.pendingSnapshot > this.handledVersion) {
        this.handledVersion = ticket.pendingSnapshot
      }
    }
    if (this.pendingVersion <= this.handledVersion) {
      this.pendingVersion = 0
    }
    return isLatest && this.pendingVersion > this.handledVersion
  }

  /**
   * 当前已结算的 mutation 版本。
   *
   * @returns 已结算版本
   */
  getHandledVersion(): number {
    return this.handledVersion
  }

  /**
   * 当前待处理的 mutation 版本。
   *
   * @returns 待处理版本（0 表示无）
   */
  getPendingVersion(): number {
    return this.pendingVersion
  }

  /**
   * 当前是否有列表加载在途。
   *
   * @returns 是否有加载在途
   */
  isLoadInFlight(): boolean {
    return this.loadInFlight
  }
}
