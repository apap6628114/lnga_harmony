import { SettingsContext } from '../SettingsContext'
import { SettingsState } from '../SettingsState'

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
    this.ctx.state.swipePageEnabled = v
    this.ctx.persist()
  }

  setThreadNavMode(v: string): void {
    this.ctx.state.threadNavMode = v
    this.ctx.persist()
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
