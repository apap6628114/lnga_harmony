import { PostInfo } from '../../model/PostInfo'
import { ThreadResult } from '../../model/ThreadResult'
import type { SavedThread } from '../../model/SavedThread'
import { getThread } from '../../service/api/ThreadApi'
import { appStore } from '../../store/AppStore'
import { withTimeout } from '../utils/TimeoutUtils'
import { applyBlacklistStateToPosts } from '../utils/BlacklistUtils'
import { preWarmPosts } from '../utils/PostWarmup'
import { getSavedThreadResult } from '../../service/SavedThreadService'
import { injectQuoteContent } from '../utils/QuoteInjection'
import { UIMaterialManager } from '../managers/UIMaterialManager'
import { floatingLayerStore } from '../../store/FloatingLayerStore'
import { resolveArchiveStartPage } from '../utils/SavedThreadPageUtils'
import { isNgaDomain } from '../utils/LinkUtils'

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
 * 全局引用弹窗活动层注册表。
 *
 * 所有页面的 `QuoteDialogStack` 都只是门面，活动层统一登记在这里：`quoteDialogDepth` 是
 * 本表长度的只读镜像（`FloatingLayerComponent` 据此决定上层浮层是否让位为 `nestedScrim`），
 * 每次增删都整表同步，不再由调用点各算各的。所有页面共用一份真源后，
 * `closeAllActiveQuoteDialogs()` 才能一次收掉跨页残留的弹窗。
 */
class QuoteDialogRegistry {
  private layers: QuoteDialogLayer[] = []
  private nextId: number = 0

  count(): number {
    return this.layers.length
  }

  allocateId(): number {
    this.nextId++
    return this.nextId
  }

  register(id: number, controller: CustomDialogController, postSync: QuoteDialogPostSync): void {
    const layer: QuoteDialogLayer = new QuoteDialogLayer()
    layer.id = id
    layer.controller = controller
    layer.postSync = postSync
    this.layers.push(layer)
    this.syncDepth()
  }

  /** 移除一层（系统返回/点击外部/控制器 close/弹窗销毁都会走到这里），重复调用幂等。 */
  remove(id: number): void {
    for (let i: number = 0; i < this.layers.length; i++) {
      if (this.layers[i].id === id) {
        this.layers.splice(i, 1)
        this.syncDepth()
        return
      }
    }
  }

  /** 从最上层开始关闭全部引用弹窗；已无弹窗时仅校正深度镜像。 */
  closeAll(): void {
    if (this.layers.length === 0) {
      this.syncDepth()
      return
    }
    const layers: QuoteDialogLayer[] = this.layers
    this.layers = []
    this.syncDepth()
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

  /** 活动层数变化后重算深度镜像（唯一写入点）。 */
  private syncDepth(): void {
    floatingLayerStore.quoteDialogDepth = this.layers.length
  }
}

const activeQuoteDialogs: QuoteDialogRegistry = new QuoteDialogRegistry()

/** 关闭所有页面上仍打开的引用弹窗；路由切页/页面隐藏/外部导航前调用。 */
export function closeAllActiveQuoteDialogs(): void {
  activeQuoteDialogs.closeAll()
}

/** 单层自愈移除入口（弹窗 aboutToDisappear 与 cancel 回调共用，幂等）。 */
export function removeActiveQuoteDialogLayer(id: number): void {
  if (id > 0) {
    activeQuoteDialogs.remove(id)
  }
}

/**
 * 引用弹窗层级管理（页面持有的门面）。
 *
 * 首层使用页面级 `scrim`；后续嵌套层让位为 `nestedScrim`，保证画面上任意时刻
 * 只有一层遮罩。所有实例共享全局活动层注册表：离页、切帖、切活动栈或页面隐藏时
 * 统一关闭，不依赖某个页面实例自己的栈。
 */
export class QuoteDialogStack {
  /** 新层应使用的遮罩。须在 register 之前读取当前活动层数。 */
  maskColor(): ResourceColor {
    return activeQuoteDialogs.count() > 0 ? UIMaterialManager.nestedScrim : UIMaterialManager.scrim
  }

  /** 分配用于 cancel 回调移除本层的 ID。 */
  allocateId(): number {
    return activeQuoteDialogs.allocateId()
  }

  /** 登记已打开的弹窗控制器。 */
  register(id: number, controller: CustomDialogController, postSync: QuoteDialogPostSync): void {
    activeQuoteDialogs.register(id, controller, postSync)
  }

  /** 移除已由系统返回/点击外部关闭的一层。 */
  remove(id: number): void {
    activeQuoteDialogs.remove(id)
  }

  /** 从最上层开始关闭全部引用弹窗；已无弹窗时为空操作。 */
  closeAll(): void {
    activeQuoteDialogs.closeAll()
  }

  /** 编辑成功后把同一 pid 的更新楼层同步给仍打开的引用弹窗。 */
  syncPost(post: PostInfo): void {
    activeQuoteDialogs.syncPost(post)
  }
}

/**
 * 单独取被引用楼层，不改变阅读页、页码或「只看楼主」筛选。
 *
 * 离线存档模式下引用头携带的是**线上页码**，而存档按**存档页序**（第 1 项 = 线上
 * `startPage`）读取；因此需要 `archiveStartPage` 把线上页码换算成存档页序。主楼只可能
 * 存在于存档确实从线上第 1 页开始保存时，否则明确提示未包含。树页/列表页本地已加载
 * 楼层命中时直接返回，不经过这套换算。
 *
 * @param tid - 主题 ID
 * @param pid - 目标楼层 pid（0 表示主楼）
 * @param page - 引用头携带的线上页码
 * @param known - 当前页面已加载的楼层（优先复用）
 * @param saved - 是否离线存档来源
 * @param archiveStartPage - 存档起始的线上页码（<=0 时现场从存档读取）
 * @returns 目标楼层
 */
export async function readQuotedFloor(tid: string, pid: number, page: number,
  known: PostInfo[], saved: boolean, archiveStartPage: number = 0): Promise<PostInfo> {
  const matches = (post: PostInfo): boolean => pid === 0 ? post.lou === 0 : post.pid === pid
  const local = known.find(matches)
  if (local) return local
  const targetPage = pid === 0 ? 1 : page
  let archivePage: number = targetPage
  if (saved) {
    const archive: SavedThread | null = appStore.savedThreadStore.getByTid(tid)
    if (archive === null) throw new Error('存档不存在或已被删除')
    const startPage: number = archiveStartPage > 0
      ? resolveArchiveStartPage(archiveStartPage)
      : resolveArchiveStartPage(archive.startPage)
    const savedPages: number = archive.savedPages > 0
      ? archive.savedPages
      : Math.max(archive.rawPages.length, 1)
    const endPage: number = startPage + savedPages - 1
    const rangeText: string = '第 ' + startPage + '-' + endPage + ' 页'
    if (pid === 0 && startPage !== 1) {
      throw new Error('未包含主楼：存档仅包含' + rangeText)
    }
    if (targetPage < startPage || targetPage > endPage) {
      throw new Error('该楼层所在页（第 ' + targetPage + ' 页）不在存档范围内：存档仅包含' + rangeText)
    }
    archivePage = targetPage - startPage + 1
  }
  const blacklist = appStore.settingsStore.getBlacklistIds()
  const keywords = appStore.settingsStore.getEnabledKeywords()
  const notes = appStore.settingsStore.getNoteMap()
  const result: ThreadResult = saved
    ? await getSavedThreadResult(tid, archivePage, blacklist, keywords, notes)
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

/**
 * 判断链接是否只在当前页面内弹出用户资料卡（不切换活动页、不离开引用上下文）。
 *
 * 覆盖应用内 `#/profile?...` 与 NGA 用户中心 `nuke.php?func=ucp`；`handleForumLink`
 * 对这两类链接走 `onProfileClick`，与头像点开资料卡是同一条非离页路径。引用弹窗内
 * 点击 `@` 个人链接因此与头像行为一致，不再先把引用弹窗栈整体关闭。
 *
 * @param href - 链接地址
 * @returns 是否非离页的资料卡链接
 */
export function isInPageProfileLink(href: string): boolean {
  if (href.startsWith('#/profile?')) {
    return true
  }
  if (!href.startsWith('http://') && !href.startsWith('https://')) {
    return false
  }
  const schemeEnd: number = href.indexOf('://')
  if (schemeEnd < 0) {
    return false
  }
  const hostStart: number = schemeEnd + 3
  const pathStart: number = href.indexOf('/', hostStart)
  if (pathStart < 0) {
    return false
  }
  const host: string = href.substring(hostStart, pathStart)
  if (!isNgaDomain(host)) {
    return false
  }
  const queryStart: number = href.indexOf('?', pathStart)
  const pathEnd: number = queryStart >= 0 ? queryStart : href.length
  if (href.substring(pathStart, pathEnd) !== '/nuke.php') {
    return false
  }
  if (queryStart < 0) {
    return false
  }
  const fragmentStart: number = href.indexOf('#', queryStart)
  const query: string = href.substring(queryStart + 1, fragmentStart >= 0 ? fragmentStart : href.length)
  const params: string[] = query.split('&')
  let isUcp: boolean = false
  let hasTarget: boolean = false
  for (let i: number = 0; i < params.length; i++) {
    const pair: string = params[i]
    const eq: number = pair.indexOf('=')
    if (eq < 0) {
      continue
    }
    const key: string = pair.substring(0, eq)
    const value: string = pair.substring(eq + 1)
    if (key === 'func' && value === 'ucp') {
      isUcp = true
    }
    if ((key === 'uid' || key === 'username') && value.length > 0) {
      hasTarget = true
    }
  }
  return isUcp && hasTarget
}

@CustomDialog
export struct QuotedFloorDialog {
  controller?: CustomDialogController
  /** 本层活动层 ID；弹窗消失时据此幂等移除自己，作为 cancel 未触发的自愈路径。 */
  layerId: number = 0
  load: () => Promise<PostInfo> = async (): Promise<PostInfo> => new PostInfo()
  @BuilderParam renderPost: (post: PostInfo) => void
  /** 所在弹窗层的楼层同步句柄（页面持有）。 */
  postSync: QuoteDialogPostSync | null = null
  @State private post: PostInfo | null = null
  @State private errorText: string = ''
  /** 每次收到页面同步的新楼层对象都递增：即使 uiRev 未变也强制重建正文。 */
  @State private renderRevision: number = 0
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
    removeActiveQuoteDialogLayer(this.layerId)
  }

  /** 接收页面编辑成功后的楼层正文更新（只处理当前弹窗展示的楼层）。 */
  private applyUpdatedPost(updated: PostInfo): void {
    if (this.post === null || this.post.pid !== updated.pid) {
      return
    }
    this.post = updated
    this.renderRevision++
    this.errorText = ''
  }

  /** 当前待渲染楼层：仅一项，键值变化时由 ForEach 重建 renderPost 内容。 */
  private renderPostItems(): PostInfo[] {
    const current: PostInfo | null = this.post
    if (current === null) {
      return []
    }
    return [current]
  }

  /**
   * 正文重建键：`pid + uiRev`，并附本地替换版本兜底。
   *
   * `PostItem` 的 @Prop 会随新对象更新，但 `BBCodeContentView.nodes` 是普通字段、
   * `cachedGroups` 只在 aboutToAppear 生成；弹窗没有 LazyForEach 键重建，必须靠
   * ForEach 键值变化销毁重建整棵正文子树，才能让编辑后的正文真正刷新。
   */
  private postRenderKey(post: PostInfo): string {
    return String(post.pid) + '_' + String(post.uiRev) + '_' + String(this.renderRevision)
  }

  build() {
    Column() {
      if (this.post !== null) {
        Scroll() {
          Column() {
            ForEach(this.renderPostItems(), (item: PostInfo) => {
              this.renderPost(item)
            }, (item: PostInfo) => this.postRenderKey(item))
          }
          .width('100%')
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

/** 打开一层引用弹窗所需的上下文（两页共用的装配参数）。 */
export class QuotedFloorDialogRequest {
  tid: string
  pid: number
  page: number
  known: PostInfo[]
  saved: boolean
  archiveStartPage: number
  renderPost: (post: PostInfo) => void

  constructor(tid: string, pid: number, page: number, known: PostInfo[], saved: boolean,
    archiveStartPage: number, renderPost: (post: PostInfo) => void) {
    this.tid = tid
    this.pid = pid
    this.page = page
    this.known = known
    this.saved = saved
    this.archiveStartPage = archiveStartPage
    this.renderPost = renderPost
  }
}

/**
 * 打开一层引用弹窗（列表页与树页共用）。
 *
 * 统一完成层 ID 分配、控制器构造、遮罩读取（register 前读取当前活动层数）与登记，
 * 并把 `layerId` 传给弹窗用于 aboutToDisappear 自愈移除。
 *
 * @param stack - 页面持有的引用弹窗栈门面
 * @param request - 打开参数（目标楼层、已加载楼层与渲染回调）
 */
export function openQuotedFloorDialog(stack: QuoteDialogStack, request: QuotedFloorDialogRequest): void {
  const layerId: number = stack.allocateId()
  const postSync: QuoteDialogPostSync = new QuoteDialogPostSync()
  const controller: CustomDialogController = new CustomDialogController({
    builder: QuotedFloorDialog({
      layerId: layerId,
      load: (): Promise<PostInfo> => readQuotedFloor(
        request.tid, request.pid, request.page, request.known, request.saved, request.archiveStartPage),
      renderPost: request.renderPost,
      postSync: postSync
    }),
    alignment: DialogAlignment.Center,
    autoCancel: true,
    width: '90%',
    cornerRadius: 24,
    backgroundColor: Color.Transparent,
    maskColor: stack.maskColor(),
    systemMaterial: UIMaterialManager.dialogMaterial,
    cancel: (): void => { stack.remove(layerId) }
  })
  stack.register(layerId, controller, postSync)
  controller.open()
}
