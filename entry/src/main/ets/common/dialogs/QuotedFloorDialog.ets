import { PostInfo } from '../../model/PostInfo'
import { ThreadResult } from '../../model/ThreadResult'
import { getThread } from '../../service/api/ThreadApi'
import { appStore } from '../../store/AppStore'
import { withTimeout } from '../utils/TimeoutUtils'
import { applyBlacklistStateToPosts } from '../utils/BlacklistUtils'
import { preWarmPosts } from '../utils/PostWarmup'
import { getSavedThreadResult } from '../../service/SavedThreadService'
import { injectQuoteContent } from '../utils/QuoteInjection'
import { UIMaterialManager } from '../managers/UIMaterialManager'
import { floatingLayerStore } from '../../store/FloatingLayerStore'

/**
 * 引用弹窗内楼层内容的同步句柄。
 *
 * 编辑成功时页面把更新后的 PostInfo 广播给仍打开的引用弹窗；弹窗只接受 pid 相同的
 * 楼层并整体替换 @State 对象，避免关闭编辑器后还显示旧正文。
 */
export class QuoteDialogPostSync {
  private apply: ((post: PostInfo) => void) | null = null

  /** 由弹窗在 aboutToAppear 绑定自身更新入口。 */
  bind(apply: (post: PostInfo) => void): void {
    this.apply = apply
  }

  /** 弹窗销毁时解除，避免持有已销毁组件的闭包。 */
  clear(): void {
    this.apply = null
  }

  /** 推送一个已更新的楼层。 */
  update(post: PostInfo): void {
    if (this.apply !== null) {
      this.apply(post)
    }
  }
}

/** 引用弹窗栈中的一层。 */
class QuoteDialogLayer {
  id: number = 0
  controller: CustomDialogController | null = null
  postSync: QuoteDialogPostSync | null = null
}

/**
 * 引用弹窗层级管理。
 *
 * 首层使用页面级 `scrim`；后续嵌套层让位为 `nestedScrim`，保证画面上任意时刻
 * 只有一层遮罩。控制器由页面持有，离页或切帖时统一关闭。
 */
export class QuoteDialogStack {
  private layers: QuoteDialogLayer[] = []
  private nextId: number = 0

  /** 新层应使用的遮罩。须在 register 之前读取当前层数。 */
  maskColor(): ResourceColor {
    return this.layers.length > 0 ? UIMaterialManager.nestedScrim : UIMaterialManager.scrim
  }

  /** 分配用于 cancel 回调移除本层的 ID。 */
  allocateId(): number {
    this.nextId++
    return this.nextId
  }

  /** 登记已打开的弹窗控制器。 */
  register(id: number, controller: CustomDialogController, postSync: QuoteDialogPostSync): void {
    const layer: QuoteDialogLayer = new QuoteDialogLayer()
    layer.id = id
    layer.controller = controller
    layer.postSync = postSync
    this.layers.push(layer)
    floatingLayerStore.quoteDialogDepth += 1
  }

  /** 移除已由系统返回/点击外部关闭的一层。 */
  remove(id: number): void {
    for (let i: number = 0; i < this.layers.length; i++) {
      if (this.layers[i].id === id) {
        this.layers.splice(i, 1)
        floatingLayerStore.quoteDialogDepth = Math.max(0, floatingLayerStore.quoteDialogDepth - 1)
        return
      }
    }
  }

  /** 从最上层开始关闭全部引用弹窗；已无弹窗时为空操作。 */
  closeAll(): void {
    if (this.layers.length === 0) {
      return
    }
    const layers: QuoteDialogLayer[] = this.layers
    this.layers = []
    floatingLayerStore.quoteDialogDepth = Math.max(0, floatingLayerStore.quoteDialogDepth - layers.length)
    for (let i: number = layers.length - 1; i >= 0; i--) {
      layers[i].controller?.close()
    }
  }

  /** 编辑成功后把同一 pid 的更新楼层同步给仍打开的引用弹窗。 */
  syncPost(post: PostInfo): void {
    for (let i: number = 0; i < this.layers.length; i++) {
      this.layers[i].postSync?.update(post)
    }
  }
}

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
  /** 所在弹窗层的楼层同步句柄（页面持有）。 */
  postSync: QuoteDialogPostSync | null = null
  @State private post: PostInfo | null = null
  @State private errorText: string = ''
  private active: boolean = false

  aboutToAppear(): void {
    this.active = true
    this.postSync?.bind((updated: PostInfo): void => {
      this.applyUpdatedPost(updated)
    })
    this.load().then((post: PostInfo): void => {
      if (this.active) this.post = post
    }).catch((error: Error): void => {
      if (this.active) this.errorText = error.message || '楼层加载失败'
    })
  }

  aboutToDisappear(): void {
    this.active = false
    this.postSync?.clear()
  }

  /** 接收页面编辑成功后的楼层正文更新（只处理当前弹窗展示的楼层）。 */
  private applyUpdatedPost(updated: PostInfo): void {
    if (this.post === null || this.post.pid !== updated.pid) {
      return
    }
    this.post = updated
    this.errorText = ''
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
        Text(this.errorText).fontColor(UIMaterialManager.adaptiveForeground).padding(20)
      } else {
        LoadingProgress().width(32).height(32).margin(20)
      }
    }.width('100%')
  }
}
