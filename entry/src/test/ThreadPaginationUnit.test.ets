import { describe, it, expect } from '@ohos/hypium'
import {
  applyReplaceEditGuard,
  EditContentGuard,
  EditGuardOutcome,
  EditGuardState,
  judgeEditGuardContent,
  MergePageResult,
  ReplaceEditGuardResult,
  resolveRefreshPlan,
  ThreadPaginationManager,
  ThreadRefreshPlan,
  ThreadRefreshTrigger
} from '../main/ets/common/managers/ThreadPaginationManager'
import { PostInfo } from '../main/ets/model/PostInfo'
import { ThreadNavMode } from '../main/ets/common/constants/Constants'
import {
  clampThreadPagingPage,
  hasThreadPagingModeChanged
} from '../main/ets/store/settings/domain/ReadingSettings'
import { floatingLayerStore, FloatingPage } from '../main/ets/store/FloatingLayerStore'

/**
 * 创建分页测试使用的帖子。
 *
 * @param pid - 帖子稳定标识
 * @param lou - 楼层号
 * @returns 测试帖子
 */
function createPost(pid: number, lou: number): PostInfo {
  const post: PostInfo = new PostInfo()
  post.pid = pid
  post.lou = lou
  return post
}

/**
 * 创建三态编辑保护测试对象。
 *
 * @param pid - 被编辑楼层 pid
 * @param oldContent - 编辑前旧正文
 * @param newContent - 编辑后提交的新正文
 * @returns 编辑保护
 */
function createEditGuard(pid: number, oldContent: string, newContent: string): EditContentGuard {
  const guard: EditContentGuard = new EditContentGuard()
  guard.pid = pid
  guard.oldContent = oldContent
  guard.newContent = newContent
  return guard
}

/**
 * 注册帖子连续分页窗口单元测试。
 */
export default function threadPaginationUnitTest(): void {
  describe('threadPaginationWindow', (): void => {
    it('commitsOnlyAdjacentPagesInBothDirections', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)
      manager.setPrefetchedPage(3, [createPost(30, 30)], 8)
      manager.setPrefetchedPage(4, [createPost(40, 40)], 8)
      manager.setPrefetchedPage(7, [createPost(70, 70)], 8)

      const page4: PostInfo[] = manager.commitPrefetchedPreviousPage()
      expect(page4.length).assertEqual(1)
      expect(manager.loadedPageStart).assertEqual(4)
      expect(manager.posts[0].pid).assertEqual(40)
      expect(manager.posts[1].pid).assertEqual(50)

      const page3: PostInfo[] = manager.commitPrefetchedPreviousPage()
      expect(page3.length).assertEqual(1)
      expect(manager.loadedPageStart).assertEqual(3)
      expect(manager.posts[0].pid).assertEqual(30)

      const missingPage6: PostInfo[] = manager.commitPrefetchedNextPage()
      expect(missingPage6.length).assertEqual(0)
      expect(manager.loadedPageEnd).assertEqual(5)

      manager.setPrefetchedPage(6, [createPost(60, 60)], 8)
      const page6: PostInfo[] = manager.commitPrefetchedNextPage()
      const page7: PostInfo[] = manager.commitPrefetchedNextPage()
      expect(page6.length).assertEqual(1)
      expect(page7.length).assertEqual(1)
      expect(manager.loadedPageEnd).assertEqual(7)
      expect(manager.pageOfIndex[0]).assertEqual(3)
      expect(manager.pageOfIndex[manager.pageOfIndex.length - 1]).assertEqual(7)
    })

    it('advancesWindowAcrossEmptyPages', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([], 5, 7)
      manager.setPrefetchedPage(4, [], 7)
      manager.setPrefetchedPage(6, [], 7)

      manager.commitPrefetchedPreviousPage()
      manager.commitPrefetchedNextPage()

      expect(manager.loadedPageStart).assertEqual(4)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.posts.length).assertEqual(0)
      expect(manager.hasPreviousPage()).assertTrue()
      expect(manager.hasNextPage()).assertTrue()
    })

    it('deduplicatesByPidInsteadOfFloorNumber', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 1)], 5, 6)
      const added: PostInfo[] = manager.prependPosts([createPost(40, 1)], 4, 6)

      expect(added.length).assertEqual(1)
      expect(manager.posts.length).assertEqual(2)
      expect(manager.posts[0].pid).assertEqual(40)
      expect(manager.posts[1].pid).assertEqual(50)
    })

    it('rejectsNonAdjacentDirectCommits', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)

      expect(manager.appendPosts([createPost(70, 70)], 7, 8).length).assertEqual(0)
      expect(manager.prependPosts([createPost(30, 30)], 3, 8).length).assertEqual(0)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.posts.length).assertEqual(1)
    })

    it('keepsOneGenerationForBidirectionalWindowGrowth', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)
      const windowGeneration: number = manager.getGeneration()

      manager.appendPosts([createPost(60, 60)], 6, 8)
      manager.prependPosts([createPost(40, 40)], 4, 7)

      expect(manager.getGeneration()).assertEqual(windowGeneration)
      expect(manager.loadedPageStart).assertEqual(4)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.totalPages).assertEqual(8)
      manager.reset()
      expect(manager.getGeneration() === windowGeneration).assertFalse()
    })

    it('mergesWindowPageInPlaceWithoutAdvancingGeneration', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)
      const windowGeneration: number = manager.getGeneration()

      const fresh: PostInfo = createPost(50, 50)
      fresh.content = 'updated'
      const result = manager.mergePage([fresh], 5, 8)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.updatedIndices[0]).assertEqual(0)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts[0].content).assertEqual('updated')
      expect(manager.posts.length).assertEqual(1)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.getGeneration()).assertEqual(windowGeneration)
    })

    it('appendsNewFloorOnLastPageWhenTotalPagesUnchanged', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      const result = manager.mergePage([createPost(50, 50), createPost(51, 51)], 5, 5)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.updatedIndices[0]).assertEqual(0)
      expect(result.appendedPosts.length).assertEqual(1)
      expect(result.appendedPosts[0].pid).assertEqual(51)
      expect(manager.posts.length).assertEqual(2)
      expect(manager.posts[1].pid).assertEqual(51)
      expect(manager.pageOfIndex[1]).assertEqual(5)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.totalPages).assertEqual(5)
    })

    it('appendsAdjacentNewPageWhenServerTotalPagesGrew', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      const oldPage: MergePageResult = manager.mergePage([createPost(50, 50)], 5, 6)
      expect(oldPage.appendedPosts.length).assertEqual(0)
      expect(manager.totalPages).assertEqual(6)

      const newPage: MergePageResult = manager.mergePage(
        [createPost(60, 60), createPost(61, 61)], 6, 6)
      expect(newPage.appendedPosts.length).assertEqual(2)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.posts.length).assertEqual(3)
      expect(manager.pageOfIndex[2]).assertEqual(6)

      /**
       * 同一新页重复提交按 pid 去重，只追加未见过的新帖。
       */
      const again: MergePageResult = manager.mergePage(
        [createPost(60, 60), createPost(62, 62)], 6, 6)
      expect(again.appendedPosts.length).assertEqual(1)
      expect(again.appendedPosts[0].pid).assertEqual(62)
      expect(manager.posts.length).assertEqual(4)
    })

    it('rejectsNonWindowOrNonAdjacentMergeAndOnlySyncsTotalPages', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)

      const farPage: MergePageResult = manager.mergePage([createPost(80, 80)], 8, 8)
      expect(farPage.updatedIndices.length).assertEqual(0)
      expect(farPage.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(1)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.totalPages).assertEqual(8)
    })

    it('refusesNewPidOnMiddleWindowPageToKeepPageOrder', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)
      manager.appendPosts([createPost(60, 60)], 6, 8)
      expect(manager.loadedPageEnd).assertEqual(6)

      /**
       * 第 5 页是窗口内页而非服务端末页（totalPages=8 > 5）：异常新 pid 不得追加。
       */
      const result: MergePageResult = manager.mergePage(
        [createPost(50, 50), createPost(55, 55)], 5, 8)
      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(2)
    })

    it('advancesWindowOnEmptyAdjacentPageMerge', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      const result: MergePageResult = manager.mergePage([], 6, 6)

      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.totalPages).assertEqual(6)
    })

    it('refusesNewPidOnLastPageWhenServerTotalPagesGrew', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      // 窗口末页 5 但服务端已翻到 6：第 5 页出现的新 pid 属异常（新楼层应在第 6 页），不得追加
      const result: MergePageResult = manager.mergePage(
        [createPost(50, 50), createPost(55, 55)], 5, 6)
      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(1)
      expect(manager.totalPages).assertEqual(6)

      // 随后相邻新页整页追加，新楼层到达窗口
      const next: MergePageResult = manager.mergePage([createPost(60, 60)], 6, 6)
      expect(next.appendedPosts.length).assertEqual(1)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.posts.length).assertEqual(2)
    })

    it('mergeConsumesPrefetchAndKeepsPidSetInSync', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)
      manager.setPrefetchedPage(6, [createPost(60, 60)], 6)
      expect(manager.hasPrefetchedPage(6)).assertTrue()

      // mergePage 提交相邻新页后清除该页预取缓存（与 appendPosts 语义一致）
      manager.mergePage([createPost(60, 60)], 6, 6)
      expect(manager.hasPrefetchedPage(6)).assertFalse()
      expect(manager.posts.length).assertEqual(2)

      // 相邻下一页携带同一 pid：loadedPidSet 已登记，追加被去重但窗口仍推进
      const dup: PostInfo[] = manager.appendPosts([createPost(60, 60)], 7, 7)
      expect(dup.length).assertEqual(0)
      expect(manager.loadedPageEnd).assertEqual(7)
      expect(manager.posts.length).assertEqual(2)
    })

    it('mergeLastPageAppendIsIdempotentByPid', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)
      manager.mergePage([createPost(50, 50), createPost(51, 51)], 5, 5)
      expect(manager.posts.length).assertEqual(2)

      // 同一页再次合并：51 已登记，只原地更新不重复追加
      const again: MergePageResult = manager.mergePage(
        [createPost(50, 50), createPost(51, 51)], 5, 5)
      expect(again.updatedIndices.length).assertEqual(2)
      expect(again.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(2)
    })

    it('bumpsUiRevOnContentChangeToDriveKeyRefresh', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)
      expect(manager.posts[0].uiRev).assertEqual(0)

      // 内容变化：uiRev 递增（LazyForEach 键值 pid_0 -> pid_1，触发该楼层重建刷新）
      const fresh: PostInfo = createPost(50, 50)
      fresh.content = 'updated'
      const result: MergePageResult = manager.mergePage([fresh], 5, 8)
      expect(result.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('updated')
      expect(manager.posts[0].uiRev).assertEqual(1)

      // 内容相同：替换对象但 uiRev 保持不变（键值稳定、组件复用、无冗余重建）
      const same: PostInfo = createPost(50, 50)
      same.content = 'updated'
      const again: MergePageResult = manager.mergePage([same], 5, 8)
      expect(again.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('updated')
      expect(manager.posts[0].uiRev).assertEqual(1)
    })

    it('skipsStaleCacheOverwriteWhenProtectedContentMismatches', 0, (): void => {
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 8)

      // 模拟乐观更新：用户编辑提交新正文
      manager.posts[0].content = 'new text after edit'
      manager.posts[0].uiRev++

      // 静默刷新返回 read.php 旧缓存（仍是编辑前旧正文），且与保护值不一致 → 跳过覆盖
      const stale: PostInfo = createPost(50, 50)
      stale.content = 'old cached text'
      const protectedContent: Map<number, string> = new Map<number, string>()
      protectedContent.set(50, 'new text after edit')
      const result: MergePageResult = manager.mergePage([stale], 5, 8, protectedContent)

      expect(result.updatedIndices.length).assertEqual(0)
      expect(manager.posts[0].content).assertEqual('new text after edit')
      expect(manager.posts[0].uiRev).assertEqual(1)

      // 缓存失效后服务端返回新正文（与保护值一致）→ 正常覆盖确认；
      // 内容一致则 uiRev 不变，无冗余重建
      const confirmed: PostInfo = createPost(50, 50)
      confirmed.content = 'new text after edit'
      const confirmedResult: MergePageResult = manager.mergePage(
        [confirmed], 5, 8, protectedContent)
      expect(confirmedResult.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('new text after edit')
      expect(manager.posts[0].uiRev).assertEqual(1)
    })
  })

  describe('threadPaginationEditGuard', (): void => {
    it('protectsOptimisticContentWhenServerReturnsOldCache', 0, (): void => {
      /** 服务端返回编辑前旧正文（read.php/CDN 缓存未失效）：跳过覆盖，保留乐观正文。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      const initial: PostInfo = createPost(50, 50)
      initial.content = 'old body'
      manager.replaceWith([initial], 5, 8)
      manager.posts[0].content = 'new body'
      manager.posts[0].uiRev = 1

      const guard: EditContentGuard = new EditContentGuard()
      guard.pid = 50
      guard.oldContent = 'old body'
      guard.newContent = 'new body'
      const stale: PostInfo = createPost(50, 50)
      stale.content = 'old body'
      const result: MergePageResult = manager.mergePage([stale], 5, 8, undefined, guard)

      expect(result.updatedIndices.length).assertEqual(0)
      expect(result.editOutcome !== null).assertTrue()
      if (result.editOutcome !== null) {
        expect(result.editOutcome.pid).assertEqual(50)
        expect(result.editOutcome.state).assertEqual(EditGuardState.STALE)
        expect(result.editOutcome.content).assertEqual('new body')
      }
      expect(manager.posts[0].content).assertEqual('new body')
      expect(manager.posts[0].uiRev).assertEqual(1)
    })

    it('acceptsServerNormalizedContentDistinctFromOldAndNew', 0, (): void => {
      /** 服务端返回既非旧正文也非提交正文（归一化新正文）：接受服务端内容并递增 uiRev。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      const initial: PostInfo = createPost(50, 50)
      initial.content = 'old body'
      manager.replaceWith([initial], 5, 8)
      manager.posts[0].content = 'new body'
      manager.posts[0].uiRev = 1

      const guard: EditContentGuard = new EditContentGuard()
      guard.pid = 50
      guard.oldContent = 'old body'
      guard.newContent = 'new body'
      const normalized: PostInfo = createPost(50, 50)
      normalized.content = 'server normalized body'
      const result: MergePageResult = manager.mergePage([normalized], 5, 8, undefined, guard)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('server normalized body')
      expect(manager.posts[0].uiRev).assertEqual(2)
      expect(result.editOutcome !== null).assertTrue()
      if (result.editOutcome !== null) {
        expect(result.editOutcome.state).assertEqual(EditGuardState.NORMALIZED)
        expect(result.editOutcome.content).assertEqual('server normalized body')
      }
    })

    it('confirmsWhenServerReturnsSubmittedContent', 0, (): void => {
      /** 服务端返回与提交正文一致：正常确认，内容相同保持 uiRev 不抖动。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      const initial: PostInfo = createPost(50, 50)
      initial.content = 'old body'
      manager.replaceWith([initial], 5, 8)
      manager.posts[0].content = 'new body'
      manager.posts[0].uiRev = 1

      const guard: EditContentGuard = new EditContentGuard()
      guard.pid = 50
      guard.oldContent = 'old body'
      guard.newContent = 'new body'
      const confirmed: PostInfo = createPost(50, 50)
      confirmed.content = 'new body'
      const result: MergePageResult = manager.mergePage([confirmed], 5, 8, undefined, guard)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('new body')
      expect(manager.posts[0].uiRev).assertEqual(1)
      expect(result.editOutcome !== null).assertTrue()
      if (result.editOutcome !== null) {
        expect(result.editOutcome.state).assertEqual(EditGuardState.CONFIRMED)
        expect(result.editOutcome.content).assertEqual('new body')
      }
    })

    it('guardsMainFloorPidZero', 0, (): void => {
      /** 主楼在 HTML 通道 pid=0：不能被 guardPid>0 排除，旧缓存跳过、归一化接受。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      const main: PostInfo = createPost(0, 0)
      main.content = 'old main body'
      manager.replaceWith([main], 1, 3)
      manager.posts[0].content = 'new main body'
      manager.posts[0].uiRev = 1

      const guard: EditContentGuard = new EditContentGuard()
      guard.pid = 0
      guard.oldContent = 'old main body'
      guard.newContent = 'new main body'
      const stale: PostInfo = createPost(0, 0)
      stale.content = 'old main body'
      const staleResult: MergePageResult = manager.mergePage([stale], 1, 3, undefined, guard)
      expect(staleResult.updatedIndices.length).assertEqual(0)
      expect(manager.posts[0].content).assertEqual('new main body')
      expect(staleResult.editOutcome !== null).assertTrue()
      if (staleResult.editOutcome !== null) {
        expect(staleResult.editOutcome.pid).assertEqual(0)
        expect(staleResult.editOutcome.state).assertEqual(EditGuardState.STALE)
      }

      const normalized: PostInfo = createPost(0, 0)
      normalized.content = 'normalized main body'
      const normalizedResult: MergePageResult = manager.mergePage([normalized], 1, 3, undefined, guard)
      expect(normalizedResult.updatedIndices.length).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('normalized main body')
      expect(normalizedResult.editOutcome !== null).assertTrue()
      if (normalizedResult.editOutcome !== null) {
        expect(normalizedResult.editOutcome.state).assertEqual(EditGuardState.NORMALIZED)
      }
    })

    it('doesNotReportOutcomeForUnrelatedPid', 0, (): void => {
      /** 保护只作用于被编辑 pid：其他楼层正常替换且本页不产生 editOutcome。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      const peer: PostInfo = createPost(60, 60)
      peer.content = 'peer old'
      manager.replaceWith([createPost(50, 50), peer], 5, 8)
      manager.posts[0].content = 'new body'
      manager.posts[0].uiRev = 1

      const guard: EditContentGuard = new EditContentGuard()
      guard.pid = 50
      guard.oldContent = 'old body'
      guard.newContent = 'new body'
      const peerFresh: PostInfo = createPost(60, 60)
      peerFresh.content = 'peer new'
      const result: MergePageResult = manager.mergePage([peerFresh], 5, 8, undefined, guard)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.updatedIndices[0]).assertEqual(1)
      expect(manager.posts[0].content).assertEqual('new body')
      expect(manager.posts[1].content).assertEqual('peer new')
      expect(result.editOutcome === null).assertTrue()
    })
  })

  describe('threadPaginationReplaceEditGuard', (): void => {
    it('keepsOptimisticContentAndLeavesServerObjectUntouchedWhenReplacePageReturnsOldCache', 0, (): void => {
      /** 窗口外编辑后 REPLACE 目标页仍返回旧缓存：页面显示乐观正文，且不污染服务端入参对象。 */
      const oldPost: PostInfo = createPost(50, 50)
      oldPost.content = 'old body'
      oldPost.subject = 'subject'
      oldPost.uiRev = 2
      const peer: PostInfo = createPost(40, 40)
      peer.content = 'peer body'
      const pagePosts: PostInfo[] = [peer, oldPost]
      const guard: EditContentGuard = createEditGuard(50, 'old body', 'new body')

      const result: ReplaceEditGuardResult = applyReplaceEditGuard(pagePosts, guard)

      expect(result.outcome !== null).assertTrue()
      if (result.outcome !== null) {
        expect(result.outcome.pid).assertEqual(50)
        expect(result.outcome.state).assertEqual(EditGuardState.STALE)
        expect(result.outcome.content).assertEqual('new body')
      }
      expect(result.posts.length).assertEqual(2)
      expect(result.posts[1].content).assertEqual('new body')
      expect(result.posts[1].pid).assertEqual(50)
      expect(result.posts[1].subject).assertEqual('subject')
      expect(result.posts[1].uiRev).assertEqual(2)
      expect(result.effectivePost !== null).assertTrue()
      if (result.effectivePost !== null) {
        expect(result.effectivePost.content).assertEqual('new body')
      }
      /** 服务端入参数组与对象保持旧正文；仅命中楼层替换为新对象，其他楼层沿用原对象。 */
      expect(pagePosts[1].content).assertEqual('old body')
      expect(pagePosts[1] === result.posts[1]).assertFalse()
      expect(pagePosts[0] === result.posts[0]).assertTrue()
    })

    it('acceptsNormalizedContentWhenReplacePageReturnsServerNormalizedBody', 0, (): void => {
      /** REPLACE 目标页返回既非旧也非提交正文（服务端归一化）：接受服务端内容并标记 NORMALIZED。 */
      const normalized: PostInfo = createPost(50, 50)
      normalized.content = 'server normalized body'
      const pagePosts: PostInfo[] = [createPost(40, 40), normalized]
      const guard: EditContentGuard = createEditGuard(50, 'old body', 'new body')

      const result: ReplaceEditGuardResult = applyReplaceEditGuard(pagePosts, guard)

      expect(result.outcome !== null).assertTrue()
      if (result.outcome !== null) {
        expect(result.outcome.state).assertEqual(EditGuardState.NORMALIZED)
        expect(result.outcome.content).assertEqual('server normalized body')
      }
      expect(result.posts.length).assertEqual(2)
      expect(result.posts[1].content).assertEqual('server normalized body')
      expect(result.effectivePost !== null).assertTrue()
      if (result.effectivePost !== null) {
        expect(result.effectivePost.content).assertEqual('server normalized body')
        expect(result.effectivePost === normalized).assertTrue()
      }
      expect(pagePosts[1] === result.posts[1]).assertTrue()
    })

    it('confirmsSubmittedContentWhenReplacePageReturnsNewBody', 0, (): void => {
      /** REPLACE 目标页返回与提交正文一致：正常确认 CONFIRMED，沿用服务端楼层对象。 */
      const confirmedPost: PostInfo = createPost(50, 50)
      confirmedPost.content = 'new body'
      const pagePosts: PostInfo[] = [confirmedPost]
      const guard: EditContentGuard = createEditGuard(50, 'old body', 'new body')

      const result: ReplaceEditGuardResult = applyReplaceEditGuard(pagePosts, guard)

      expect(result.outcome !== null).assertTrue()
      if (result.outcome !== null) {
        expect(result.outcome.pid).assertEqual(50)
        expect(result.outcome.state).assertEqual(EditGuardState.CONFIRMED)
        expect(result.outcome.content).assertEqual('new body')
      }
      expect(result.posts.length).assertEqual(1)
      expect(result.posts[0].content).assertEqual('new body')
      expect(result.effectivePost !== null).assertTrue()
      if (result.effectivePost !== null) {
        expect(result.effectivePost === confirmedPost).assertTrue()
      }
      expect(result.posts === pagePosts).assertTrue()
    })

    it('keepsGuardPendingWhenReplacePageDoesNotContainEditedPid', 0, (): void => {
      /** REPLACE 页不含被编辑 pid：不产生判定、原样返回，调用方据此保留编辑快照继续跨页等待。 */
      const first: PostInfo = createPost(10, 10)
      first.content = 'page one'
      const second: PostInfo = createPost(20, 20)
      second.content = 'page two'
      const pagePosts: PostInfo[] = [first, second]
      const guard: EditContentGuard = createEditGuard(50, 'old body', 'new body')

      const result: ReplaceEditGuardResult = applyReplaceEditGuard(pagePosts, guard)

      expect(result.outcome === null).assertTrue()
      expect(result.effectivePost === null).assertTrue()
      expect(result.posts === pagePosts).assertTrue()
      expect(result.posts.length).assertEqual(2)
      expect(result.posts[0].content).assertEqual('page one')
      expect(result.posts[1].content).assertEqual('page two')
    })

    it('guardsMainFloorPidZeroOnReplacePage', 0, (): void => {
      /** 主楼在 HTML 通道 pid=0 是合法编辑目标：旧缓存保留乐观正文，归一化接受服务端正文。 */
      const main: PostInfo = createPost(0, 0)
      main.content = 'old main body'
      const pagePosts: PostInfo[] = [main]
      const guard: EditContentGuard = createEditGuard(0, 'old main body', 'new main body')

      const stale: ReplaceEditGuardResult = applyReplaceEditGuard(pagePosts, guard)
      expect(stale.outcome !== null).assertTrue()
      if (stale.outcome !== null) {
        expect(stale.outcome.pid).assertEqual(0)
        expect(stale.outcome.state).assertEqual(EditGuardState.STALE)
      }
      expect(stale.posts[0].content).assertEqual('new main body')
      expect(pagePosts[0].content).assertEqual('old main body')

      const normalizedMain: PostInfo = createPost(0, 0)
      normalizedMain.content = 'normalized main body'
      const normalized: ReplaceEditGuardResult = applyReplaceEditGuard([normalizedMain], guard)
      expect(normalized.outcome !== null).assertTrue()
      if (normalized.outcome !== null) {
        expect(normalized.outcome.pid).assertEqual(0)
        expect(normalized.outcome.state).assertEqual(EditGuardState.NORMALIZED)
        expect(normalized.outcome.content).assertEqual('normalized main body')
      }
      expect(normalized.posts[0].content).assertEqual('normalized main body')
    })

    it('judgesThreeStatesThroughSharedPureHelper', 0, (): void => {
      /** mergePage 与 REPLACE 共用同一三态判定纯函数：旧缓存/确认/归一化规则不会在两处漂移。 */
      const guard: EditContentGuard = createEditGuard(50, 'old body', 'new body')

      const stale: EditGuardOutcome = judgeEditGuardContent('old body', guard)
      expect(stale.pid).assertEqual(50)
      expect(stale.state).assertEqual(EditGuardState.STALE)
      expect(stale.content).assertEqual('new body')

      const confirmed: EditGuardOutcome = judgeEditGuardContent('new body', guard)
      expect(confirmed.state).assertEqual(EditGuardState.CONFIRMED)
      expect(confirmed.content).assertEqual('new body')

      const normalized: EditGuardOutcome = judgeEditGuardContent('server normalized body', guard)
      expect(normalized.state).assertEqual(EditGuardState.NORMALIZED)
      expect(normalized.content).assertEqual('server normalized body')
    })
  })

  describe('threadRefreshPlan', (): void => {
    it('topRefreshesWindowStartWithoutExtendingTail', 0, (): void => {
      /** 顶部下拉刷新当前窗口起始页（不是当前可见页/末页），且不追加后续页。 */
      const plan: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.TOP, 3, 5, 5, 8, true)

      expect(plan.page).assertEqual(3)
      expect(plan.extendTail).assertFalse()
    })

    it('topRefreshSinglePageUsesStartPage', 0, (): void => {
      /** 传统单页窗口下窗口起始页即当前页。 */
      const plan: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.TOP, 5, 5, 5, 5, false)

      expect(plan.page).assertEqual(5)
      expect(plan.extendTail).assertFalse()
    })

    it('bottomRefreshExtendsTailOnlyInSeamlessMode', 0, (): void => {
      /** 底部下拉刷新末页；只有无缝模式允许把新增后续页追加进连续窗口。 */
      const seamless: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BOTTOM, 2, 5, 5, 8, true)
      const paged: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BOTTOM, 2, 5, 5, 8, false)

      expect(seamless.page).assertEqual(5)
      expect(seamless.extendTail).assertTrue()
      expect(paged.page).assertEqual(5)
      expect(paged.extendTail).assertFalse()
    })

    it('buttonOnLastPageUsesTailRulePerMode', 0, (): void => {
      /** 末页刷新按钮等价于末页刷新：无缝模式可扩展，滑页/传统翻页只原地刷新。 */
      const seamless: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BUTTON, 2, 6, 6, 6, true)
      const paged: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BUTTON, 2, 6, 6, 6, false)

      expect(seamless.page).assertEqual(6)
      expect(seamless.extendTail).assertTrue()
      expect(paged.page).assertEqual(6)
      expect(paged.extendTail).assertFalse()
    })

    it('buttonOnNonLastPageRefreshesVisiblePageOnly', 0, (): void => {
      /** 非末页按钮刷新当前可见页，不把窗口末页当作刷新目标，也不追加新页。 */
      const seamless: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BUTTON, 1, 5, 3, 8, true)
      const paged: ThreadRefreshPlan = resolveRefreshPlan(
        ThreadRefreshTrigger.BUTTON, 1, 5, 3, 8, false)

      expect(seamless.page).assertEqual(3)
      expect(seamless.extendTail).assertFalse()
      expect(paged.page).assertEqual(3)
      expect(paged.extendTail).assertFalse()
    })
  })

  describe('threadPaginationRefreshBoundaries', (): void => {
    it('updatePageCountKeepsWindowAndOnlyGrowsTotal', 0, (): void => {
      /** 总页数同步保持窗口不变且只增不减；更小的服务端值不得回退已加载范围。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      manager.updatePageCount(7)
      expect(manager.totalPages).assertEqual(7)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.posts.length).assertEqual(1)

      manager.updatePageCount(3)
      expect(manager.totalPages).assertEqual(7)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.hasNextPage()).assertTrue()
    })

    it('updatePageCountNeverDropsBelowWindowEnd', 0, (): void => {
      /** 即使 totalPages 参数小于窗口末页，也以窗口末页为下界保持不变量。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 6)

      manager.updatePageCount(2)

      expect(manager.totalPages).assertEqual(6)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
    })

    it('mergesVisibleMiddlePageInPlaceWithoutTouchingWindow', 0, (): void => {
      /** 非末页按钮刷新：窗口内页原地替换，异常新 pid 不追加，窗口与页序不变。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(20, 20)], 2, 6)
      manager.appendPosts([createPost(30, 30)], 3, 6)
      manager.appendPosts([createPost(40, 40)], 4, 6)
      const updated: PostInfo = createPost(30, 30)
      updated.content = 'refreshed page 3'

      const result: MergePageResult = manager.mergePage(
        [updated, createPost(35, 35)], 3, 6)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.updatedIndices[0]).assertEqual(1)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts[1].content).assertEqual('refreshed page 3')
      expect(manager.posts.length).assertEqual(3)
      expect(manager.loadedPageStart).assertEqual(2)
      expect(manager.loadedPageEnd).assertEqual(4)
      expect(manager.pageOfIndex[0]).assertEqual(2)
      expect(manager.pageOfIndex[2]).assertEqual(4)
    })

    it('mergesWindowStartRefreshKeepingWindowAndMonotonicTotal', 0, (): void => {
      /** 顶部刷新多页窗口起始页：只更新该页内容，窗口不变；更小总页数不回退。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(30, 30)], 3, 5)
      manager.appendPosts([createPost(40, 40)], 4, 5)
      manager.appendPosts([createPost(50, 50)], 5, 5)
      const updated: PostInfo = createPost(30, 30)
      updated.content = 'refreshed page 3'

      const result: MergePageResult = manager.mergePage(
        [updated, createPost(31, 31)], 3, 4)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(3)
      expect(manager.loadedPageStart).assertEqual(3)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.totalPages).assertEqual(5)
    })

    it('mergesSinglePageSwipeRefreshUpdatingTotalWithoutAdvancingWindow', 0, (): void => {
      /** 滑页末页刷新遇到服务端翻页：只更新当前页并同步 totalPages，不向当前 pane 追加新页。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)
      const updated: PostInfo = createPost(50, 50)
      updated.content = 'refreshed last page'

      const result: MergePageResult = manager.mergePage(
        [updated, createPost(51, 51)], 5, 6)

      expect(result.updatedIndices.length).assertEqual(1)
      expect(result.appendedPosts.length).assertEqual(0)
      expect(manager.posts.length).assertEqual(1)
      expect(manager.loadedPageStart).assertEqual(5)
      expect(manager.loadedPageEnd).assertEqual(5)
      expect(manager.totalPages).assertEqual(6)
    })

    it('mergesAdjacentNewPageOnlyWhenCallerElectsToExtendTail', 0, (): void => {
      /** 无缝末页刷新才继续请求并合并相邻新页；第 5 页先同步总页数，第 6 页整页追加。 */
      const manager: ThreadPaginationManager = new ThreadPaginationManager()
      manager.replaceWith([createPost(50, 50)], 5, 5)

      const oldLast: MergePageResult = manager.mergePage([createPost(50, 50)], 5, 6)
      expect(oldLast.appendedPosts.length).assertEqual(0)
      expect(manager.totalPages).assertEqual(6)

      const newLast: MergePageResult = manager.mergePage(
        [createPost(60, 60), createPost(61, 61)], 6, 6)
      expect(newLast.appendedPosts.length).assertEqual(2)
      expect(manager.loadedPageEnd).assertEqual(6)
      expect(manager.posts.length).assertEqual(3)
      expect(manager.pageOfIndex[2]).assertEqual(6)
    })
  })

  describe('threadPagingModeNormalization', (): void => {
    it('normalizesOnlyWhenEffectiveModeChanges', 0, (): void => {
      /**
       * 生效值（navMode / canSwipe）任一改变即需归一化；调用方用 canSwipePage() 把
       * SEAMLESS 下无效的 swipePageEnabled 变化折叠为 canSwipe 不变（false → false）。
       */
      expect(hasThreadPagingModeChanged(
        ThreadNavMode.SEAMLESS, false, ThreadNavMode.SEAMLESS, false)).assertFalse()
      expect(hasThreadPagingModeChanged(
        ThreadNavMode.SEAMLESS, false, ThreadNavMode.PAGE, false)).assertTrue()
      expect(hasThreadPagingModeChanged(
        ThreadNavMode.PAGE, false, ThreadNavMode.PAGE, true)).assertTrue()
      expect(hasThreadPagingModeChanged(
        ThreadNavMode.PAGE, true, ThreadNavMode.SEAMLESS, false)).assertTrue()
      expect(hasThreadPagingModeChanged(
        ThreadNavMode.PAGE, true, ThreadNavMode.PAGE, true)).assertFalse()
    })

    it('clampsCurrentDisplayPageIntoValidRange', 0, (): void => {
      /** 归一化重建以当前 displayPage 为目标；越界与无有效窗口时收敛到合法页。 */
      expect(clampThreadPagingPage(3, 8)).assertEqual(3)
      expect(clampThreadPagingPage(9, 8)).assertEqual(8)
      expect(clampThreadPagingPage(0, 8)).assertEqual(1)
      expect(clampThreadPagingPage(-2, 8)).assertEqual(1)
      expect(clampThreadPagingPage(2, 0)).assertEqual(1)
    })
  })

  describe('floatingLayerQuoteCleanup', (): void => {
    it('clearsQuoteLayersBeforeDroppingStack', 0, (): void => {
      /**
       * `clear()` 必须先调用注册的引用弹窗清理回调（真实模块注册为 closeAll），再清空浮层栈；
       * 回调未注册时才兜底把 quoteDialogDepth 归零。
       */
      let cleanupCalls: number = 0
      let depthSeenByCleanup: number = -1
      floatingLayerStore.setQuoteDialogCleanup((): void => {
        cleanupCalls++
        depthSeenByCleanup = floatingLayerStore.quoteDialogDepth
        /* 模拟注册表 closeAll：整表清空后重算深度镜像为 0。 */
        floatingLayerStore.quoteDialogDepth = 0
      })
      floatingLayerStore.push(FloatingPage.IMAGE_VIEWER)
      floatingLayerStore.quoteDialogDepth = 2
      floatingLayerStore.clear()
      expect(cleanupCalls).assertEqual(1)
      expect(depthSeenByCleanup).assertEqual(2)
      expect(floatingLayerStore.size).assertEqual(0)
      expect(floatingLayerStore.quoteDialogDepth).assertEqual(0)

      floatingLayerStore.setQuoteDialogCleanup(null)
      floatingLayerStore.quoteDialogDepth = 3
      floatingLayerStore.clear()
      expect(floatingLayerStore.quoteDialogDepth).assertEqual(0)
    })
  })
}
