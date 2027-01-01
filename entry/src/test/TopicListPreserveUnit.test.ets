import { describe, expect, it } from '@ohos/hypium'
import {
  TOPIC_LIST_PAGE_SIZE,
  TopicPassiveLoadTicket,
  TopicPassiveRefreshCoordinator,
  TopicPreserveMergeResult,
  alignPreservedCurrentPage,
  mergePreservedTopicWindow
} from '../main/ets/common/utils/TopicListPreserveMerge'
import { TopicPaginationManager } from '../main/ets/common/managers/TopicPaginationManager'

/** 被动保留合并测试用主题条目。 */
class PreserveTestTopic {
  /** 主题 ID。 */
  tid: string = ''

  /**
   * 创建测试主题。
   *
   * @param tid - 主题 ID
   */
  constructor(tid: string) {
    this.tid = tid
  }
}

/**
 * 读取主题条目的 tid。
 *
 * @param item - 主题条目
 * @returns 主题 ID
 */
function tidOf(item: object): string {
  return String((item as Record<string, Object>)['tid'] ?? '')
}

/**
 * 生成一段连续 tid 的测试主题列表。
 *
 * @param start - 起始数字 tid（含）
 * @param count - 条数
 * @returns 主题列表
 */
function createTopics(start: number, count: number): object[] {
  const topics: object[] = []
  for (let i = 0; i < count; i++) {
    topics.push(new PreserveTestTopic(String(start + i)))
  }
  return topics
}

/**
 * 生成一段连续 tid 的字符串列表。
 *
 * @param start - 起始数字 tid（含）
 * @param count - 条数
 * @returns tid 列表
 */
function createTidRange(start: number, count: number): string[] {
  const tids: string[] = []
  for (let i = 0; i < count; i++) {
    tids.push(String(start + i))
  }
  return tids
}

/**
 * 用 tid 字符串列表构造测试主题列表。
 *
 * @param tids - tid 列表
 * @returns 主题列表
 */
function createTopicsFromTids(tids: string[]): object[] {
  const topics: object[] = []
  for (let i = 0; i < tids.length; i++) {
    topics.push(new PreserveTestTopic(tids[i]))
  }
  return topics
}

/**
 * 把合并结果装回真实分页管理器，模拟下一次翻页。
 *
 * @param merged - 合并结果
 * @returns 分页管理器
 */
function managerFromMerge(merged: TopicPreserveMergeResult): TopicPaginationManager {
  const manager: TopicPaginationManager = new TopicPaginationManager()
  manager.replaceWith(merged.threads, merged.currentPage, merged.totalPages)
  return manager
}

/**
 * 断言列表内 tid 无重复、数量与预期一致。
 *
 * @param topics - 主题列表
 * @param expectedCount - 期望条数
 * @returns 去重后的 tid 集合
 */
function collectUniqueTids(topics: object[], expectedCount: number): Set<string> {
  const seen: Set<string> = new Set()
  for (let i = 0; i < topics.length; i++) {
    const tid: string = tidOf(topics[i])
    expect(seen.has(tid)).assertFalse()
    seen.add(tid)
  }
  expect(topics.length).assertEqual(expectedCount)
  expect(seen.size).assertEqual(expectedCount)
  return seen
}

/**
 * 注册主题列表被动保留合并与刷新调度单元测试。
 */
export default function topicListPreserveUnitTest(): void {
  describe('topicListPreserveMerge', (): void => {
    it('realignsAfterRemovingFirstPageFavoriteAndFillsGapOnNextPage', 0, (): void => {
      const oldWindow: object[] = createTopics(1, 40)
      const newFirstPage: object[] = createTopicsFromTids(
        createTidRange(1, 4).concat(createTidRange(6, 16)))

      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        newFirstPage, oldWindow, ['5'], 5)

      expect(merged.totalPages).assertEqual(5)
      expect(merged.threads.length).assertEqual(39)
      expect(merged.currentPage).assertEqual(1)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[0])).assertEqual('1')
      expect(tidOf(merged.threads[19])).assertEqual('21')
      expect(tidOf(merged.threads[20])).assertEqual('22')
      expect(tidOf(merged.threads[38])).assertEqual('40')

      const manager: TopicPaginationManager = managerFromMerge(merged)
      const added: object[] = manager.appendWith(createTopics(22, 20), 2, 5)

      expect(added.length).assertEqual(1)
      expect(tidOf(added[0])).assertEqual('41')
      expect(manager.currentPage).assertEqual(2)
      expect(manager.threads.length).assertEqual(40)
      const seen: Set<string> = collectUniqueTids(manager.threads, 40)
      expect(seen.has('5')).assertFalse()
      expect(seen.has('41')).assertTrue()
    })

    it('keepsAllItemsWithoutDuplicateAfterAddingFavorite', 0, (): void => {
      const oldWindow: object[] = createTopics(1, 40)
      const firstPageTids: string[] = ['new']
      const oldFirstPageTids: string[] = createTidRange(1, 19)
      for (let i = 0; i < oldFirstPageTids.length; i++) {
        firstPageTids.push(oldFirstPageTids[i])
      }
      const newFirstPage: object[] = createTopicsFromTids(firstPageTids)

      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        newFirstPage, oldWindow, [], 5)

      expect(merged.threads.length).assertEqual(41)
      expect(merged.currentPage).assertEqual(2)
      expect(merged.totalPages).assertEqual(5)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[0])).assertEqual('new')
      expect(tidOf(merged.threads[20])).assertEqual('20')
      expect(tidOf(merged.threads[40])).assertEqual('40')

      const manager: TopicPaginationManager = managerFromMerge(merged)
      const added: object[] = manager.appendWith(createTopics(40, 20), 3, 5)

      expect(added.length).assertEqual(19)
      expect(tidOf(added[0])).assertEqual('41')
      expect(manager.currentPage).assertEqual(3)
      const seen: Set<string> = collectUniqueTids(manager.threads, 60)
      expect(seen.has('new')).assertTrue()
      expect(seen.has('40')).assertTrue()
      expect(seen.has('59')).assertTrue()
    })

    it('keepsPageWhenRefreshHasNoChanges', 0, (): void => {
      const oldWindow: object[] = createTopics(1, 60)
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), oldWindow, [], 5)

      expect(merged.threads.length).assertEqual(60)
      expect(merged.currentPage).assertEqual(3)
      expect(merged.totalPages).assertEqual(5)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[0])).assertEqual('1')
      expect(tidOf(merged.threads[59])).assertEqual('60')

      const atLastPage: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), oldWindow, [], 3)
      expect(atLastPage.currentPage).assertEqual(3)
      expect(atLastPage.hasMore).assertFalse()
    })

    it('truncatesWindowAndClampsPageWhenTotalPagesShrinks', 0, (): void => {
      const oldWindow: object[] = createTopics(1, 80)
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), oldWindow, [], 3)

      expect(merged.totalPages).assertEqual(3)
      expect(merged.threads.length).assertEqual(60)
      expect(merged.currentPage).assertEqual(3)
      expect(merged.hasMore).assertFalse()
      expect(tidOf(merged.threads[59])).assertEqual('60')

      const shrunkToTwo: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), createTopics(1, 100), [], 2)
      expect(shrunkToTwo.threads.length).assertEqual(40)
      expect(shrunkToTwo.currentPage).assertEqual(2)
      expect(shrunkToTwo.hasMore).assertFalse()
    })

    it('dropsWindowWhenServerReportsSinglePage', 0, (): void => {
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), createTopics(1, 60), ['1'], 1)

      expect(merged.threads.length).assertEqual(20)
      expect(merged.currentPage).assertEqual(1)
      expect(merged.totalPages).assertEqual(1)
      expect(merged.hasMore).assertFalse()
      expect(tidOf(merged.threads[0])).assertEqual('1')
      expect(tidOf(merged.threads[19])).assertEqual('20')
    })

    it('clearsWindowWhenServerReportsZeroPages', 0, (): void => {
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        [], createTopics(1, 40), [], 0)

      expect(merged.threads.length).assertEqual(0)
      expect(merged.currentPage).assertEqual(1)
      expect(merged.totalPages).assertEqual(0)
      expect(merged.hasMore).assertFalse()
      expect(alignPreservedCurrentPage(39, 0)).assertEqual(1)
      expect(alignPreservedCurrentPage(0, 5)).assertEqual(1)
    })

    it('keepsWindowWhenFirstPageEmptyButMorePagesRemain', 0, (): void => {
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        [], createTopics(1, 40), [], 3)

      expect(merged.threads.length).assertEqual(40)
      expect(merged.currentPage).assertEqual(2)
      expect(merged.totalPages).assertEqual(3)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[0])).assertEqual('1')
      expect(tidOf(merged.threads[39])).assertEqual('40')
    })

    it('deduplicatesTidsBeforeAligningPage', 0, (): void => {
      const firstPageTids: string[] = createTidRange(1, 19)
      firstPageTids.push('1')
      const newFirstPage: object[] = createTopicsFromTids(firstPageTids)
      const existing: object[] = createTopics(20, 20)

      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        newFirstPage, existing, [], 3)

      expect(merged.threads.length).assertEqual(39)
      expect(merged.currentPage).assertEqual(1)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[18])).assertEqual('19')
      expect(tidOf(merged.threads[19])).assertEqual('20')
      const seen: Set<string> = collectUniqueTids(merged.threads, 39)
      expect(seen.has('1')).assertTrue()
      expect(seen.has('39')).assertTrue()
    })

    it('realignsWhenRemovedFavoriteWasInLaterLoadedPage', 0, (): void => {
      const oldWindow: object[] = createTopics(1, 40)
      const merged: TopicPreserveMergeResult = mergePreservedTopicWindow(
        createTopics(1, TOPIC_LIST_PAGE_SIZE), oldWindow, ['25'], 5)

      expect(merged.threads.length).assertEqual(39)
      expect(merged.currentPage).assertEqual(1)
      expect(merged.hasMore).assertTrue()
      expect(tidOf(merged.threads[24])).assertEqual('26')

      const manager: TopicPaginationManager = managerFromMerge(merged)
      const newPageTwoTids: string[] = createTidRange(21, 4).concat(createTidRange(26, 16))
      const added: object[] = manager.appendWith(createTopicsFromTids(newPageTwoTids), 2, 5)

      expect(added.length).assertEqual(1)
      expect(tidOf(added[0])).assertEqual('41')
      expect(manager.currentPage).assertEqual(2)
      const seen: Set<string> = collectUniqueTids(manager.threads, 40)
      expect(seen.has('25')).assertFalse()
      expect(seen.has('41')).assertTrue()
    })

    it('clampsAlignedPageToValidRange', 0, (): void => {
      expect(alignPreservedCurrentPage(39, 5)).assertEqual(1)
      expect(alignPreservedCurrentPage(40, 5)).assertEqual(2)
      expect(alignPreservedCurrentPage(41, 5)).assertEqual(2)
      expect(alignPreservedCurrentPage(60, 5)).assertEqual(3)
      expect(alignPreservedCurrentPage(100, 3)).assertEqual(3)
      expect(alignPreservedCurrentPage(100, 1)).assertEqual(1)
      expect(alignPreservedCurrentPage(-1, 5)).assertEqual(1)
    })
  })

  describe('topicPassiveRefreshCoordinator', (): void => {
    it('retriesPendingVersionAfterSupersededBackgroundRefresh', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(1)).assertTrue()
      expect(coordinator.nextPassiveVersion()).assertEqual(1)
      const background: TopicPassiveLoadTicket = coordinator.beginLoad(1)
      expect(coordinator.nextPassiveVersion()).assertEqual(0)
      expect(coordinator.getHandledVersion()).assertEqual(0)

      const pageTwo: TopicPassiveLoadTicket = coordinator.beginLoad(2)
      expect(pageTwo.pendingSnapshot).assertEqual(0)
      expect(coordinator.completeLoad(background, false)).assertFalse()
      expect(coordinator.isLoadInFlight()).assertTrue()
      expect(coordinator.getHandledVersion()).assertEqual(0)
      expect(coordinator.getPendingVersion()).assertEqual(1)

      expect(coordinator.completeLoad(pageTwo, false)).assertTrue()
      expect(coordinator.isLoadInFlight()).assertFalse()
      expect(coordinator.nextPassiveVersion()).assertEqual(1)
      const retry: TopicPassiveLoadTicket = coordinator.beginLoad(1)
      expect(retry.pendingSnapshot).assertEqual(1)
      expect(coordinator.completeLoad(retry, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(1)
      expect(coordinator.getPendingVersion()).assertEqual(0)
      expect(coordinator.nextPassiveVersion()).assertEqual(0)
    })

    it('doesNotAdvanceHandledBeforePageOneLoadCompletes', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(3)).assertTrue()
      const ticket: TopicPassiveLoadTicket = coordinator.beginLoad(1)

      expect(coordinator.getHandledVersion()).assertEqual(0)
      expect(coordinator.completeLoad(ticket, false)).assertTrue()
      expect(coordinator.getHandledVersion()).assertEqual(0)
      expect(coordinator.getPendingVersion()).assertEqual(3)
      expect(coordinator.nextPassiveVersion()).assertEqual(3)
    })

    it('settlesWhenActivePageOneLoadStartedAfterMutation', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(4)).assertTrue()
      const ticket: TopicPassiveLoadTicket = coordinator.beginLoad(1)

      expect(ticket.pendingSnapshot).assertEqual(4)
      expect(coordinator.completeLoad(ticket, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(4)
      expect(coordinator.getPendingVersion()).assertEqual(0)
      expect(coordinator.nextPassiveVersion()).assertEqual(0)
    })

    it('rerunsWhenNewMutationArrivesDuringBackgroundRefresh', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(1)).assertTrue()
      const first: TopicPassiveLoadTicket = coordinator.beginLoad(1)
      expect(coordinator.observe(2)).assertTrue()
      expect(coordinator.observe(2)).assertFalse()

      expect(coordinator.completeLoad(first, true)).assertTrue()
      expect(coordinator.getHandledVersion()).assertEqual(1)
      expect(coordinator.getPendingVersion()).assertEqual(2)
      expect(coordinator.nextPassiveVersion()).assertEqual(2)

      const second: TopicPassiveLoadTicket = coordinator.beginLoad(1)
      expect(second.pendingSnapshot).assertEqual(2)
      expect(coordinator.completeLoad(second, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(2)
      expect(coordinator.getPendingVersion()).assertEqual(0)
    })

    it('settlesCompletedAttemptEvenWhenRequestFailed', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(5)).assertTrue()
      const failed: TopicPassiveLoadTicket = coordinator.beginLoad(1)

      expect(coordinator.completeLoad(failed, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(5)
      expect(coordinator.getPendingVersion()).assertEqual(0)
      expect(coordinator.nextPassiveVersion()).assertEqual(0)
      expect(coordinator.observe(5)).assertFalse()
      expect(coordinator.observe(6)).assertTrue()
    })

    it('ignoresStaleTicketAfterReset', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(2)).assertTrue()
      const stale: TopicPassiveLoadTicket = coordinator.beginLoad(1)

      coordinator.reset(5)
      expect(coordinator.getHandledVersion()).assertEqual(5)
      expect(coordinator.getPendingVersion()).assertEqual(0)
      expect(coordinator.isLoadInFlight()).assertFalse()
      expect(coordinator.completeLoad(stale, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(5)
      expect(coordinator.observe(2)).assertFalse()
      expect(coordinator.observe(6)).assertTrue()
    })

    it('doesNotStartSecondBackgroundLoadWhileOneIsInFlight', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(1)).assertTrue()
      const first: TopicPassiveLoadTicket = coordinator.beginLoad(1)
      expect(coordinator.observe(1)).assertFalse()
      expect(coordinator.nextPassiveVersion()).assertEqual(0)
      expect(coordinator.completeLoad(first, true)).assertFalse()
      expect(coordinator.getHandledVersion()).assertEqual(1)
    })

    it('pageTwoLoadDoesNotSettlePendingSnapshot', 0, (): void => {
      const coordinator: TopicPassiveRefreshCoordinator = new TopicPassiveRefreshCoordinator()
      coordinator.reset(0)
      expect(coordinator.observe(7)).assertTrue()
      const pageTwo: TopicPassiveLoadTicket = coordinator.beginLoad(2)

      expect(pageTwo.pendingSnapshot).assertEqual(0)
      expect(coordinator.completeLoad(pageTwo, false)).assertTrue()
      expect(coordinator.getHandledVersion()).assertEqual(0)
      expect(coordinator.getPendingVersion()).assertEqual(7)
      expect(coordinator.nextPassiveVersion()).assertEqual(7)
    })
  })
}
