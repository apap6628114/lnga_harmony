import { PostInfo } from '../../model/PostInfo'
import { ThreadResult } from '../../model/ThreadResult'
import { getThread } from '../../service/api/ThreadApi'
import { appStore } from '../../store/AppStore'
import { withTimeout } from '../utils/TimeoutUtils'
import { applyBlacklistStateToPosts } from '../utils/BlacklistUtils'
import { preWarmPosts } from '../utils/PostWarmup'
import { getSavedThreadResult } from '../../service/SavedThreadService'
import { injectQuoteContent } from '../utils/QuoteInjection'

/** 单独取被引用楼层，不改变阅读页、页码或「只看楼主」筛选。 */
export async function readQuotedFloor(tid: string, pid: number, page: number,
  known: PostInfo[], saved: boolean): Promise<PostInfo> {
  const matches = (post: PostInfo): boolean => pid === 0 ? post.lou === 0 : post.pid === pid
  const local = known.find(matches)
  if (local) return local
  const targetPage = pid === 0 ? 1 : page
  const blacklist = appStore.settingsStore.getBlacklistIds()
  const keywords = appStore.settingsStore.getEnabledKeywords()
  const notes = appStore.settingsStore.getNoteMap()
  const result: ThreadResult = saved
    ? await getSavedThreadResult(tid, targetPage, blacklist, keywords, notes)
    : await withTimeout<ThreadResult>(getThread(appStore.auth.token, tid, pid === 0 ? '' : String(pid),
      '', String(targetPage), blacklist, keywords, notes), 15000)
  if (!result.ok) throw new Error(result.error || '楼层加载失败')
  const post = result.posts.find(matches)
  if (!post) throw new Error('该楼层不存在或不可见')
  applyBlacklistStateToPosts([post], blacklist)
  await preWarmPosts([post], false)
  injectQuoteContent([post], known)
  return post
}

@CustomDialog
export struct QuotedFloorDialog {
  controller?: CustomDialogController
  load: () => Promise<PostInfo> = async (): Promise<PostInfo> => new PostInfo()
  @BuilderParam renderPost: (post: PostInfo) => void
  @State private post: PostInfo | null = null
  @State private errorText: string = ''
  private active: boolean = false

  aboutToAppear(): void {
    this.active = true
    this.load().then((post: PostInfo): void => {
      if (this.active) this.post = post
    }).catch((error: Error): void => {
      if (this.active) this.errorText = error.message || '楼层加载失败'
    })
  }

  aboutToDisappear(): void {
    this.active = false
  }

  build() {
    Column() {
      if (this.post !== null) {
        Scroll() {
          this.renderPost(this.post)
        }
        .width('100%').scrollBar(BarState.Off)
        .constraintSize({ maxHeight: '75%' })
      } else if (this.errorText.length > 0) {
        Text(this.errorText).padding(20)
      } else {
        LoadingProgress().width(32).height(32).margin(20)
      }
    }.width('100%')
  }
}
