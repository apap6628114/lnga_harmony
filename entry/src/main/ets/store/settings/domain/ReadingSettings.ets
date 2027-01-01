import { SettingsContext } from '../SettingsContext'
import { SettingsState } from '../SettingsState'
import { KEY_THREAD_PAGING_VERSION } from '../../../common/constants/AppStorageKeys'
import { bumpAppStorageVersion } from '../../../common/utils/AppStorageVersion'

/**
 * 判断与分页结构有关的生效模式是否真正改变（纯函数，不读写 AppStorage）。
 *
 * `canSwipe` 是「是否处于滑页翻页」的生效值（`threadNavMode === PAGE && swipePageEnabled`），
 * 因此 SEAMLESS 下切换 `swipePageEnabled` 不会让 canSwipe 变化，不会被误判为需要重建窗口。
 *
 * @param prevNavMode - 上次生效的楼层导航模式
 * @param prevCanSwipe - 上次生效的是否滑页翻页
 * @param nextNavMode - 新的楼层导航模式
 * @param nextCanSwipe - 新的是否滑页翻页
 * @returns 是否需要归一化当前分页窗口
 */
export function hasThreadPagingModeChanged(prevNavMode: string, prevCanSwipe: boolean,
  nextNavMode: string, nextCanSwipe: boolean): boolean {
  return prevNavMode !== nextNavMode || prevCanSwipe !== nextCanSwipe
}

/**
 * 把当前显示页钳制到服务端有效页范围（纯函数）。
 *
 * @param displayPage - 当前显示页
 * @param totalPages - 服务端总页数（<=0 表示尚无有效窗口）
 * @returns 1..max(totalPages, 1) 范围内的目标页
 */
export function clampThreadPagingPage(displayPage: number, totalPages: number): number {
  if (totalPages <= 0) return 1
  if (displayPage < 1) return 1
  if (displayPage > totalPages) return totalPages
  return displayPage
}

/**
 * 阅读设置域子 store。
 *
 * 承载帖子翻页模式（无缝 / 分页）、帖子阅读样式（列表 / 递进树）、向前预加载页数，
 * 以及是否记录帖子阅读进度字段及其 setter。
 */
export class ReadingSettings {
  private ctx: SettingsContext

  constructor(ctx: SettingsContext) {
    this.ctx = ctx
  }

  setSwipePageEnabled(v: boolean): void {
    const changed: boolean = this.ctx.state.swipePageEnabled !== v
    this.ctx.state.swipePageEnabled = v
    this.ctx.persist()
    /* 运行中切换需通知已挂载（含被活动栈保留/隐藏）的 ThreadPanel 归一化分页窗口。 */
    if (changed) bumpAppStorageVersion(KEY_THREAD_PAGING_VERSION)
  }

  setThreadNavMode(v: string): void {
    const changed: boolean = this.ctx.state.threadNavMode !== v
    this.ctx.state.threadNavMode = v
    this.ctx.persist()
    if (changed) bumpAppStorageVersion(KEY_THREAD_PAGING_VERSION)
  }

  /** 设置帖子阅读样式（`ThreadRenderMode.LIST` / `ThreadRenderMode.TREE`，仅作默认值） */
  setThreadRenderMode(v: string): void {
    this.ctx.state.threadRenderMode = v
    this.ctx.persist()
  }

  setQuoteDialogEnabled(v: boolean): void {
    this.ctx.state.quoteDialogEnabled = v
    this.ctx.persist()
  }

  /** 设置预加载页数（0~5，0 表示关闭预加载） */
  setPrefetchPageCount(v: number): void {
    this.ctx.state.prefetchPageCount = Math.max(0, Math.min(5, v))
    this.ctx.persist()
  }

  setAutoResumeReading(v: boolean): void {
    this.ctx.state.autoResumeReading = v
    this.ctx.persist()
  }

  /** 设置是否记录帖子阅读进度 */
  setRecordReadingProgress(enabled: boolean): void {
    this.ctx.state.recordReadingProgress = enabled
    this.ctx.persist()
  }

  /** 从持久化对象加载阅读字段 */
  load(saved: SettingsState): void {
    this.ctx.state.swipePageEnabled = saved.swipePageEnabled === true
    if (saved.threadNavMode !== undefined) this.ctx.state.threadNavMode = saved.threadNavMode
    if (saved.threadRenderMode !== undefined) this.ctx.state.threadRenderMode = saved.threadRenderMode
    this.ctx.state.quoteDialogEnabled = saved.quoteDialogEnabled === true
    if (saved.prefetchPageCount !== undefined) {
      this.ctx.state.prefetchPageCount = saved.prefetchPageCount
    }
    if (saved.recordReadingProgress !== undefined) {
      this.ctx.state.recordReadingProgress = saved.recordReadingProgress
    }
    this.ctx.state.autoResumeReading = saved.autoResumeReading === true
  }
}
