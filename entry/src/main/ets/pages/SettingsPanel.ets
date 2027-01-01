/**
 * 设置面板。
 *
 * 列表按「分组」组织（容器见 `common/components/SettingGroup.ets`）：
 * 外观 → 阅读 → 显示与加载 → 内容过滤 → 智能与语音 → 交互与设备 → 数据与存储 →
 * 账号 → 高级，退出登录独立成块放在最后。**分组不渲染组标题**，只靠卡片边界与留白
 * 分隔；下面的分组名只用于代码组织与后续维护，不上屏。
 *
 * 排序依据：高频在上、组内由粗到细（如阅读组按「结构 → 翻页 → 预取 → 续读」）、
 * 不可逆动作最后且与普通工具项分开。新增设置项时先判断归属组，**不要**按功能上线
 * 顺序往列表末尾追加（旧版就是这样堆出 8 个无语义块、首屏全是低频项的）。
 *
 * 选项之间的依赖关系统一由 `SettingsDependencyPolicy` 判定：当前条件下不生效的行
 * 置灰并拦截交互，行内副标题说明原因，**不重置已保存的值**（条件恢复后按原值生效）；
 * 部分生效的项（如预加载页数）保持可调，只在副标题里说明当前适用范围。
 */


import { appStore } from '../store/AppStore'
import { routerStore, Screen } from '../store/RouterStore'
import { logoutOrchestrator } from '../service/LogoutOrchestrator'
import {
  AppColors,
  ImageLoadStrategy,
  SettingsIconColors,
  ThreadNavMode,
  ThreadRenderMode,
  THEME_OPTIONS,
  ThemeOption
} from '../common/constants/Constants'
import { TipsDialog, SelectDialog, CustomContentDialog } from '@kit.ArkUI'
import { ActionOption, CredentialPasswordContent, SelectRadioResult } from '../common/dialogs/Dialogs'
import { PanelNavBar } from '../common/components/PanelNavBar'
import { SettingRow, SettingToggleRow, SettingPickerRow } from '../common/components/SettingRow'
import { SettingGroup, SettingGroupDivider, SettingDangerRow } from '../common/components/SettingGroup'
import { serializeCredentialExport } from '../common/security/CredentialExportCrypto'
import { storageStatistics } from '@kit.CoreFileKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { common, contextConstant } from '@kit.AbilityKit'
import type { AiProviderProfile } from '../model/AiConfig'
import { TitleScrollEffect } from '../common/utils/TitleScrollEffect'
import { UIMaterialManager } from '../common/managers/UIMaterialManager'
import { movingPhotoCacheDir } from '../common/media/MovingPhotoCache'
import { draftStore } from '../common/managers/DraftStore'
import { draftMediaStore } from '../common/media/DraftMediaStore'
import { removeDirRecursively } from '../common/utils/FileUtils'
import { pickDocumentToSave, writeTextToUri } from '../common/utils/FilePickUtils'
import { SettingsDependencyPolicy } from '../common/utils/SettingsDependencyPolicy'

@Component
export struct SettingsPanel {
  @StorageProp('themeName') themeName: string = 'light'
  @StorageProp('statusBarHeight') statusBarHeight: number = 0
  @StorageProp('aiConfigVersion') @Watch('onAiConfigVersionChange') aiConfigVersion: number = 0
  /**
   * 数据管理版本号（迁移 / 导入 / 清空本地数据后由 AppStore bump）。
   *
   * 设置页的 @State 镜像是一次性快照；导入/清空会重载 SettingsStore，但不会重建本页实例，
   * 版本变化时由 syncFromStore() 重新读取全部镜像。
   */
  @StorageProp('dataManagementVersion') @Watch('onDataManagementVersionChange') dataManagementVersion: number = 0
  /** 当前帖子内容字号，用于响应字体设置页的实时更新。 */
  @StorageProp('contentFontSize') contentFontSize: number = 15
  /** 当前帖子列表字号，与内容字号一起显示在「字体大小」行（字体页有两档）。 */
  @StorageProp('topicFontSize') topicFontSize: number = 15
  /** 视频默认静音（全局播放策略，此处与播放器内的喇叭按钮同源）。 */
  @StorageProp('videoMuted') videoMuted: boolean = false
  /**
   * 本地数据迁移状态（`MigrationStatus` 字符串值，见 AppStorageKeys）。
   *
   * 迁移有失败/部分成功时在「数据管理」入口显示警示徽标——迁移是用户数据相关动作，
   * 不能只写日志（设计文档 §5.5）。
   */
  @StorageProp('migrationStatus') migrationStatus: string = ''
  /** 智感握姿（镜像状态，驱动「功能键靠左」的可用态）。 */
  @State private gripEnabled: boolean = appStore.settings.smartGrip
  /** 功能键方向（镜像状态，禁用时不会写入）。 */
  @State private manualLeft: boolean = appStore.settings.manualLeft
  @State cacheSizeText: string = ''
  @State clearingCache: boolean = false
  /**
   * 设置页设置项镜像（阅读 / 显示 / 设备 / 账号 / 高级）。
   *
   * V1 只观测 `@State` 本身，`appStore.settings` 是普通对象字段；设置页内改一项后，
   * 依赖它的行的可用态与角标必须从这里重新求值。每个镜像只在对应回调里与 store
   * 同步写入，另在 dataManagementVersion 变化时由 syncFromStore() 从 store 整体重读；
   * 口径与持久化字段一一对应。
   */
  @State private threadRenderMode: string = appStore.settings.threadRenderMode
  @State private threadNavMode: string = appStore.settings.threadNavMode
  @State private prefetchPageCount: number = appStore.settings.prefetchPageCount
  @State private quoteDialogEnabled: boolean = appStore.settings.quoteDialogEnabled
  @State private swipePageEnabled: boolean = appStore.settings.swipePageEnabled
  @State private progressEnabled: boolean = appStore.settings.recordReadingProgress
  @State private autoResumeReading: boolean = appStore.settings.autoResumeReading
  @State private imageLoadStrategy: string = appStore.settings.imageLoadStrategy
  @State private showTopicPreview: boolean = appStore.settings.showTopicPreview
  /** 显示签名（镜像状态，避免数据导入/清空重载后仍显示旧值）。 */
  @State private showSignature: boolean = appStore.settings.showSignature
  /** 内置网页浏览（镜像状态）。 */
  @State private useInternalWebView: boolean = appStore.settings.useInternalWebView
  /** 自动签到（镜像状态）。 */
  @State private autoCheckin: boolean = appStore.settings.autoCheckin
  /** 调试模式（镜像状态）。 */
  @State private debugMode: boolean = appStore.settings.debugMode
  @State aiProviderBadge: string = '未配置 AI'
  /** 标题栏渐变模糊与偏色的滚动联动进度。 */
  @State titleScrollEffectProgress: number = 0
  /** 滚动容器当前视口高度。 */
  @State scrollViewportHeight: number = 1
  /** 凭证导出弹窗的密码输入（供 CustomContentDialog 内容构件双向绑定）。 */
  @State exportPassword: string = ''

  /** 设置页滚动控制器。 */
  private scroller: Scroller = new Scroller()

  /** 按滚动容器绝对偏移同步标题栏视觉效果。 */
  private syncTitleScrollEffect(): void {
    const progress: number = TitleScrollEffect.getProgress(
      this.scroller.currentOffset().yOffset,
      this.statusBarHeight
    )
    if (TitleScrollEffect.shouldUpdateProgress(this.titleScrollEffectProgress, progress)) {
      this.titleScrollEffectProgress = progress
    }
  }

  clearCacheDialogController?: CustomDialogController = new CustomDialogController({
    backgroundColor: Color.Transparent,
    systemMaterial: UIMaterialManager.dialogMaterial,
    maskColor: UIMaterialManager.scrim,
    builder: TipsDialog({
      imageRes: $r('app.media.settings_clear_cache'),
      title: '清除缓存',
      // 文案必须点明草稿：`filesDir/drafts` 是**不可再生的用户数据**（还没发出去的正文），
      // 与下面那些"能重新下载"的缓存性质不同。原文案只说「图片等资源需要重新加载」，
      // 会把"草稿一起没"变成用户没预期到的损失（见 DRAFT_MEDIA_PLAN.md 阶段 4 的取舍说明）。
      content: '确定要清除所有缓存吗？\n清除后图片等资源需要重新加载\n未发送的草稿与草稿中的图片也会被删除',
      primaryButton: {
        value: '清除',
        fontColor: AppColors.white,
        background: AppColors.destructive,
        action: () => {
          this.clearCache()
        }
      },
      secondaryButton: {
        value: '取消'
      }
    }),
    autoCancel: true
  })

  imageStrategyDialogController?: CustomDialogController
  threadNavDialogController?: CustomDialogController
  threadRenderDialogController?: CustomDialogController
  prefetchPageDialogController?: CustomDialogController
  exportCredentialDialogController?: CustomDialogController
  logoutDialogController?: CustomDialogController = new CustomDialogController({
    backgroundColor: Color.Transparent,
    systemMaterial: UIMaterialManager.dialogMaterial,
    maskColor: UIMaterialManager.scrim,
    builder: TipsDialog({
      imageRes: $r('app.media.settings_logout'),
      title: '退出登录',
      content: '确定要退出登录吗？\n退出后需要重新输入账号密码登录',
      primaryButton: {
        value: '退出',
        fontColor: AppColors.white,
        background: AppColors.destructive,
        action: async () => {
          await logoutOrchestrator.logout(this.getUIContext())
        }
      },
      secondaryButton: {
        value: '取消'
      }
    }),
    autoCancel: true
  })

  /** 凭证导出弹窗的自定义内容（按钮随密码位数切换激活态，故自绘在内容区）。 */
  @Builder
  exportPasswordContent() {
    CredentialPasswordContent({
      password: this.exportPassword,
      minLength: 8,
      confirmLabel: '导出',
      onPasswordChange: (value: string): void => { this.exportPassword = value },
      onConfirm: (password: string): void => {
        this.exportCredentialDialogController?.close()
        this.exportEncryptedCredential(password)
      },
      onCancel: (): void => { this.exportCredentialDialogController?.close() }
    })
  }

  /**
   * 构造选项类对话框的 radioContent。
   *
   * 官方 `SelectDialog` 的选项是 `SheetInfo[]`，选中即触发该项 action；
   * 这里把「选中 → 应用设置」的回调直接挂在每一项上，交互与迁移前的
   * ActionSheetDialog（点选项立即生效）保持一致。
   *
   * @param options - 选项表
   * @param current - 当前生效取值（用于换算初始选中下标）
   * @param onPick - 选中回调
   * @returns 官方单选列表内容与初始下标
   */
  private buildRadioContent(options: ActionOption[], current: number,
    onPick: (value: number) => void): SelectRadioResult {
    const result: SelectRadioResult = new SelectRadioResult()
    for (let i = 0; i < options.length; i++) {
      const opt: ActionOption = options[i]
      if (opt.value === current) {
        result.selectedIndex = i
      }
      result.items.push({
        title: opt.label,
        action: (): void => { onPick(opt.value) }
      })
    }
    return result
  }

  aboutToAppear(): void {
    this.syncFromStore()
    this.refreshCacheSize()
  }

  aboutToDisappear() {
    this.clearCacheDialogController = undefined
    this.logoutDialogController = undefined
    this.imageStrategyDialogController = undefined
    this.threadNavDialogController = undefined
    this.threadRenderDialogController = undefined
    this.prefetchPageDialogController = undefined
    this.exportCredentialDialogController = undefined
  }

  private onAiConfigVersionChange(): void {
    this.updateAiBadge()
  }

  /** 数据管理版本变化（迁移/导入/清空重载 Store 后）：重读设置 Store 到全部页面镜像。 */
  private onDataManagementVersionChange(): void {
    this.syncFromStore()
  }

  /**
   * 从设置 Store 重新读取本页全部镜像状态。
   *
   * 数据导入后 AppStore 会重载 SettingsStore；清空本地数据会调用 SettingsStore.reset()（不重载），
   * 两条路径都会 bump dataManagementVersion。清空路径由 reset() 经由统一发布把全部 AppStorage
   * 键写回默认值，因此这里的镜像重读后与 @StorageProp / AppStorage.get 消费者保持一致。
   * 本页的 @State 镜像是一次性快照，不随 store 自动更新，必须在这里重读。
   * 只做 store -> @State 的单项同步，不调用任何 setter、不写 AppStorage，避免写回循环；
   * 各 Toggle 回调中的可用性守卫与同值早退仍保留，程序化镜像更新不会反向写回 store。
   */
  private syncFromStore(): void {
    this.gripEnabled = appStore.settings.smartGrip
    this.manualLeft = appStore.settings.manualLeft
    this.threadRenderMode = appStore.settings.threadRenderMode
    this.threadNavMode = appStore.settings.threadNavMode
    this.prefetchPageCount = appStore.settings.prefetchPageCount
    this.quoteDialogEnabled = appStore.settings.quoteDialogEnabled
    this.swipePageEnabled = appStore.settings.swipePageEnabled
    this.progressEnabled = appStore.settings.recordReadingProgress
    this.autoResumeReading = appStore.settings.autoResumeReading
    this.imageLoadStrategy = appStore.settings.imageLoadStrategy
    this.showTopicPreview = appStore.settings.showTopicPreview
    this.showSignature = appStore.settings.showSignature
    this.useInternalWebView = appStore.settings.useInternalWebView
    this.autoCheckin = appStore.settings.autoCheckin
    this.debugMode = appStore.settings.debugMode
    this.updateAiBadge()
  }

  private formatSize(bytes: number): string {
    if (bytes < 1024) {
      return bytes + ' B'
    }
    const kb: number = bytes / 1024
    if (kb < 1024) {
      return kb.toFixed(1) + ' KB'
    }
    const mb: number = kb / 1024
    if (mb < 1024) {
      return mb.toFixed(1) + ' MB'
    }
    const gb: number = mb / 1024
    return gb.toFixed(2) + ' GB'
  }

  /**
   * 刷新「清除缓存」行的容量徽标。
   *
   * 徽标 = 系统 cache 目录 + **草稿占用**（`filesDir/drafts` 与 `filesDir/draft_media`）。
   * 必须把草稿并进来：`bundleStats.cacheSize` **只统计 cache 目录**，而"清除缓存"会把
   * 草稿与草稿媒体副本一起删掉——不显示的话用户看到的数字与"清掉的东西"对不上
   * （`DRAFT_MEDIA_PLAN.md` §8.6 记过这条瑕疵）。
   */
  private refreshCacheSize(): void {
    storageStatistics.getCurrentBundleStats((err: BusinessError, bundleStats: storageStatistics.BundleStats) => {
      const draftBytes: number = this.draftBytes()
      if (!err) {
        const total: number = bundleStats.cacheSize + draftBytes
        this.cacheSizeText = draftBytes > 0
          ? this.formatSize(total) + ' · 草稿 ' + this.formatSize(draftBytes)
          : this.formatSize(total)
      } else {
        this.cacheSizeText = draftBytes > 0
          ? '未知 · 草稿 ' + this.formatSize(draftBytes)
          : '未知'
      }
    })
  }

  /**
   * 统计草稿正文与草稿媒体副本的占用。
   *
   * 目录扫描是同步 IO，但目录规模是"用户还没发出去的草稿"级别（0 到几个），
   * 且只在设置页出现与"清除缓存"之后各调一次。
   *
   * @returns 字节数
   */
  private draftBytes(): number {
    return draftStore.totalBytes() + draftMediaStore.totalBytes()
  }

  private async clearCache(): Promise<void> {
    if (this.clearingCache) {
      return
    }
    this.clearingCache = true
    let context: common.UIAbilityContext | null = null
    let originArea: number = 0
    let appContext: common.Context | null = null
    let originAppArea: number = 0
    try {
      context = this.getUIContext().getHostContext() as common.UIAbilityContext
      originArea = context.area
      /* filesDir 随 `area` 变化，必须在切换分区**之前**取：播放器写缓存用的是默认分区的
         filesDir（见 `MovingPhotoCache`）。若在 `area = EL2` 之后再读，一旦默认分区不是
         EL2，这里算出的就是另一个目录，"清除缓存"会静默失效。 */
      const abilityFilesDir: string = context.filesDir
      const dirs: string[] = []

      context.area = contextConstant.AreaMode.EL1
      dirs.push(context.cacheDir)
      context.area = contextConstant.AreaMode.EL2
      dirs.push(context.cacheDir)
      /* 动态照片播放器的封面/视频缓存：位于持久目录 filesDir 下，
         不在上面的 cacheDir 范围内，必须显式加入，否则"清除缓存"清不掉它。
         另注：整目录删除不避让正在播放的实例（播放器下次点播放会报错并收起），
         缓存淘汰路径本身是避让的（见 MovingPhotoCache 的占用计数）。 */
      dirs.push(movingPhotoCacheDir(abilityFilesDir))
      /* 编辑器草稿与草稿媒体副本（同为 filesDir 下的持久目录）。两条都必须在**切换分区之前**
         取到的 `abilityFilesDir` 上拼，理由与上一行相同；清完还会同步清掉内存里的草稿缓存，
         否则本次进程内再打开编辑器会读到已被删除的草稿记录。 */
      dirs.push(draftStore.directory)
      dirs.push(draftMediaStore.directory)

      appContext = context.getApplicationContext()
      originAppArea = appContext.area
      appContext.area = contextConstant.AreaMode.EL1
      dirs.push(appContext.cacheDir)
      appContext.area = contextConstant.AreaMode.EL2
      dirs.push(appContext.cacheDir)

      for (let i = 0; i < dirs.length; i++) {
        /* 必须递归删：`fileIo.rmdirSync` 只删空目录（13900032 Directory not empty），
           而这些目录里必然有文件——直接用它只会静默失败，「缓存已清除」名不副实 */
        removeDirRecursively(dirs[i])
      }
      /* 草稿目录被删后必须同步清内存缓存：`draftStore` 的缓存是"读过就记住"的，
         不清的话本次进程内再打开编辑器还会恢复出已经被删掉的草稿；
         `draftMediaStore` 的根目录也要重建（它被整目录删掉了）。 */
      draftStore.reloadAfterClear()
      draftMediaStore.reloadAfterClear()
      this.refreshCacheSize()
      appStore.showToast('缓存已清除')
    } catch (e) {
      appStore.showToast('清除缓存失败')
    } finally {
      if (context) {
        context.area = originArea
      }
      if (appContext) {
        appContext.area = originAppArea
      }
      this.clearingCache = false
    }
  }

  private async handleExport(): Promise<void> {
    const token = appStore.auth.token
    const session = appStore.getSession(token)
    if (!session) {
      appStore.showToast('未找到登录会话')
      return
    }

    this.exportPassword = ''
    this.exportCredentialDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: CustomContentDialog({
        primaryTitle: '加密导出凭证',
        secondaryTitle: '导出的文件将使用此密码加密，导入时需要再次输入（至少 8 位）。',
        contentBuilder: (): void => { this.exportPasswordContent() }
        // 不传 buttons：官方按钮区不支持动态激活态（见 CredentialPasswordContent 说明），
        // 「取消 / 导出」由内容区自绘。
      }),
      autoCancel: true
    })
    this.exportCredentialDialogController?.open()
  }

  private async exportEncryptedCredential(password: string): Promise<void> {
    try {
      const token = appStore.auth.token
      const session = appStore.getSession(token)
      if (!session) {
        appStore.showToast('未找到登录会话')
        return
      }

      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const userName = session?.nickName || `User${session?.uid ?? ''}`
      // 统一走 FilePickUtils 的保存链路：UTF-8 分块写 + try/finally 关闭 fd
      // （凭证密文很小，但旧分支的单次 writeSync 无返回值校验，截断时无感知）
      const uri: string = await pickDocumentToSave(context, `nga_${userName}.ngacred`,
        'NGA 凭证|.ngacred')

      if (uri.length === 0) {
        return
      }

      const content = await serializeCredentialExport({ uid: session.uid, cid: session.cid }, password)
      const written: boolean = await writeTextToUri(uri, content)
      if (!written) {
        appStore.showToast('账号凭证导出失败，请重试')
        return
      }
      appStore.showToast('账号凭证已加密导出')
    } catch (e) {
      appStore.showToast((e as Error).message || '导出失败')
    }
  }

  private imageStrategyLabel(strategy: string): string {
    if (strategy === ImageLoadStrategy.MANUAL) {
      return '手动加载'
    }
    if (strategy === ImageLoadStrategy.WIFI_ONLY) {
      return 'WiFi下加载'
    }
    return '始终加载'
  }

  private imageStrategyOptions(): ActionOption[] {
    return [
      { label: '始终加载（主动式）', value: 0 },
      { label: '手动加载（被动式）', value: 1 },
      { label: '只在WiFi下加载', value: 2 },
    ]
  }

  private threadNavLabel(mode: string): string {
    if (mode === ThreadNavMode.PAGE) {
      return '传统翻页'
    }
    return '无缝加载'
  }

  private threadNavOptions(): ActionOption[] {
    return [
      { label: '无缝加载（连续滚动）', value: parseInt(ThreadNavMode.SEAMLESS) },
      { label: '传统翻页（跳转器换页）', value: parseInt(ThreadNavMode.PAGE) },
    ]
  }

  private showThreadNavPicker(): void {
    if (!this.canUseThreadNav()) {
      return
    }
    const radio: SelectRadioResult = this.buildRadioContent(
      this.threadNavOptions(),
      parseInt(this.threadNavMode),
      (v: number): void => {
        appStore.settingsStore.setThreadNavMode(String(v))
        this.threadNavMode = String(v)
      }
    )
    this.threadNavDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: SelectDialog({
        title: '帖子楼层导航',
        selectedIndex: radio.selectedIndex,
        radioContent: radio.items,
        confirm: { value: '确定' }
      }),
      autoCancel: true
    })
    this.threadNavDialogController?.open()
  }

  private threadRenderLabel(mode: string): string {
    if (mode === ThreadRenderMode.TREE) {
      return '递进树'
    }
    return '列表'
  }

  private threadRenderOptions(): ActionOption[] {
    return [
      { label: '列表（自然楼层）', value: parseInt(ThreadRenderMode.LIST) },
      { label: '递进树（引用关系）', value: parseInt(ThreadRenderMode.TREE) },
    ]
  }

  private showThreadRenderPicker(): void {
    const radio: SelectRadioResult = this.buildRadioContent(
      this.threadRenderOptions(),
      parseInt(this.threadRenderMode),
      (v: number): void => {
        appStore.settingsStore.setThreadRenderMode(String(v))
        this.threadRenderMode = String(v)
      }
    )
    this.threadRenderDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: SelectDialog({
        title: '帖子阅读样式',
        selectedIndex: radio.selectedIndex,
        radioContent: radio.items,
        confirm: { value: '确定' }
      }),
      autoCancel: true
    })
    this.threadRenderDialogController?.open()
  }

  private prefetchPageLabel(count: number): string {
    if (count <= 0) {
      return '关闭'
    }
    return `${count} 页`
  }

  private prefetchPageOptions(): ActionOption[] {
    const options: ActionOption[] = []
    for (let i = 0; i <= 5; i++) {
      options.push({
        label: i === 0 ? '关闭（不预加载）' : `${i} 页`,
        value: i
      })
    }
    return options
  }

  private showPrefetchPagePicker(): void {
    const radio: SelectRadioResult = this.buildRadioContent(
      this.prefetchPageOptions(),
      this.prefetchPageCount,
      (v: number): void => {
        appStore.settingsStore.setPrefetchPageCount(v)
        this.prefetchPageCount = v
      }
    )
    this.prefetchPageDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: SelectDialog({
        title: '预加载页数',
        selectedIndex: radio.selectedIndex,
        radioContent: radio.items,
        confirm: { value: '确定' }
      }),
      autoCancel: true
    })
    this.prefetchPageDialogController?.open()
  }

  private showImageStrategyPicker(): void {
    const radio: SelectRadioResult = this.buildRadioContent(
      this.imageStrategyOptions(),
      parseInt(this.imageLoadStrategy),
      (v: number): void => {
        appStore.settingsStore.setImageLoadStrategy(String(v))
        this.imageLoadStrategy = String(v)
      }
    )
    this.imageStrategyDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.scrim,
      builder: SelectDialog({
        title: '图片加载模式',
        selectedIndex: radio.selectedIndex,
        radioContent: radio.items,
        confirm: { value: '确定' }
      }),
      autoCancel: true
    })
    this.imageStrategyDialogController?.open()
  }

  /**
   * 「字体大小」行的当前值。
   *
   * 字体设置页把「帖子内容」与「帖子列表」分成两档独立可调，只显示内容字号会让
   * 用户以为列表字号没调整（原先只显示 contentFontSize）。
   */
  private fontSizeBadge(): string {
    return `帖子 ${this.contentFontSize} / 列表 ${this.topicFontSize}`
  }

  private updateAiBadge(): void {
    const profile: AiProviderProfile | null = appStore.settingsStore.getActiveAiProfile()
    if (profile) {
      this.aiProviderBadge = profile.name
    } else if (appStore.settings.aiProfiles.length > 0) {
      this.aiProviderBadge = '未选择 AI'
    } else {
      this.aiProviderBadge = '未配置 AI'
    }
  }

  /**
   * 当前阅读样式是否为递进树。
   *
   * @returns 是否递进树
   */
  private isTreeReading(): boolean {
    return SettingsDependencyPolicy.isTreeRenderMode(this.threadRenderMode)
  }

  /**
   * 帖子楼层导航是否可调。
   *
   * 两种默认阅读样式下都存在列表阅读消费路径（默认列表直接挂载；默认递进树可切换为列表阅读，
   * 以 threadForceList 挂载同一 ThreadPanel），因此不再按默认 TREE 禁用。
   *
   * @returns 是否可用
   */
  private canUseThreadNav(): boolean {
    return SettingsDependencyPolicy.isThreadNavAvailable(this.threadRenderMode)
  }

  /**
   * 左右滑动翻页是否可调。
   *
   * 只看楼层导航是否为传统翻页；默认树样式切换为列表阅读后同样消费该设置。
   *
   * @returns 是否可调
   */
  private canUseSwipePage(): boolean {
    return SettingsDependencyPolicy.isSwipePageAvailable(this.threadRenderMode, this.threadNavMode)
  }

  /**
   * 自动恢复阅读位置是否可调。
   *
   * @returns 是否可调
   */
  private canAutoResume(): boolean {
    return SettingsDependencyPolicy.isAutoResumeAvailable(this.progressEnabled)
  }

  /**
   * 功能键靠左是否可调。
   *
   * @returns 是否可调
   */
  private canManualGripSide(): boolean {
    return SettingsDependencyPolicy.isManualGripSideAvailable(this.gripEnabled)
  }

  /**
   * 显示帖子预览图是否可调。
   *
   * @returns 是否可调
   */
  private canShowTopicPreview(): boolean {
    return SettingsDependencyPolicy.isTopicPreviewAvailable(this.imageLoadStrategy)
  }

  /**
   * 帖子楼层导航行的副标题：默认树样式下说明切换为列表阅读后生效。
   *
   * @returns 适用范围说明，默认列表样式下为空串
   */
  private threadNavHint(): string {
    return this.isTreeReading() ? '切换到列表阅读时生效' : ''
  }

  /**
   * 左右滑动翻页行的副标题：区分缺的是传统翻页还是列表阅读上下文。
   *
   * @returns 条件/适用范围说明，条件全部满足时为空串
   */
  private swipePageHint(): string {
    const hints: string[] = []
    if (this.threadNavMode !== ThreadNavMode.PAGE) {
      hints.push('需先选择传统翻页')
    }
    if (this.isTreeReading()) {
      hints.push('切换到列表阅读时生效')
    }
    return hints.join('；')
  }

  /**
   * 预加载页数行的副标题。
   *
   * 传统翻页下帖子连续窗口不预取，此时仅主题列表消费该设置；默认树样式下无缝加载时，
   * 切换为列表阅读后同样按预加载页数预取，不能误报成仅用于主题列表。
   *
   * @returns 适用范围说明，帖子与主题列表都生效时为空串
   */
  private prefetchHint(): string {
    if (!SettingsDependencyPolicy.isThreadPrefetchAvailable(this.threadRenderMode, this.threadNavMode)) {
      return '传统翻页下仅用于主题列表预加载'
    }
    if (this.isTreeReading()) {
      return '切换到列表阅读时生效'
    }
    return ''
  }

  /**
   * 弹窗查看引用楼层行的副标题：树页同样消费该设置，避免被误认为失效。
   *
   * @returns 递进树下的适用范围说明
   */
  private quoteDialogHint(): string {
    return this.isTreeReading() ? '递进树下同样生效（点击帖内楼层链接）' : ''
  }

  /**
   * 自动恢复阅读位置行的副标题。
   *
   * @returns 不可用时说明原因，可用时为空串
   */
  private autoResumeHint(): string {
    return this.canAutoResume() ? '' : '需先开启记录阅读进度'
  }

  /**
   * 功能键靠左行的副标题。
   *
   * @returns 不可用时说明原因，可用时为空串
   */
  private manualLeftHint(): string {
    return this.canManualGripSide() ? '' : '需先关闭智感握姿'
  }

  /**
   * 显示帖子预览图行的副标题：说明图片加载模式带来的限制。
   *
   * @returns 当前图片策略下的适用范围说明
   */
  private topicPreviewHint(): string {
    if (this.imageLoadStrategy === ImageLoadStrategy.MANUAL) {
      return '手动加载模式下不显示预览图（设置已保留）'
    }
    if (this.imageLoadStrategy === ImageLoadStrategy.WIFI_ONLY) {
      return '仅 WiFi 下显示预览图'
    }
    return ''
  }

  build() {
    Stack() {
      Column() {
        Scroll(this.scroller) {
          Column() {
            /* 分组顺序：外观 → 阅读 → 显示与加载 → 内容过滤 → 智能与语音 → 交互与设备
               → 数据与存储 → 账号 → 高级 → 退出登录。
               排序依据：高频在上、组内由粗到细、不可逆动作最后且独立成块。 */
            SettingGroup({ content: (): void => { this.appearanceContent() } })
            SettingGroup({ content: (): void => { this.readingContent() } })
            SettingGroup({ content: (): void => { this.displayContent() } })
            SettingGroup({ content: (): void => { this.filterContent() } })
            SettingGroup({ content: (): void => { this.assistantContent() } })
            SettingGroup({ content: (): void => { this.deviceContent() } })
            SettingGroup({ content: (): void => { this.storageContent() } })
            SettingGroup({ content: (): void => { this.accountContent() } })
            SettingGroup({ content: (): void => { this.advancedContent() } })
            SettingGroup({ topMargin: 32, content: (): void => { this.logoutContent() } })
          }
          .width('100%').alignItems(HorizontalAlign.Center).padding({ bottom: 32 })
        }
        .layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
        .contentStartOffset(TitleScrollEffect.getContentStartOffset(this.statusBarHeight))
        .linearGradientBlur(
          TitleScrollEffect.getBlurRadius(this.titleScrollEffectProgress),
          {
            fractionStops: TitleScrollEffect.getBlurStops(this.scrollViewportHeight, this.statusBarHeight),
            direction: GradientDirection.Bottom
          }
        )
        .onAreaChange((oldValue: Area, newValue: Area): void => {
          if (typeof newValue.height === 'number' && newValue.height !== this.scrollViewportHeight) {
            this.scrollViewportHeight = newValue.height
          }
        })
        .onDidScroll((): void => {
          this.syncTitleScrollEffect()
        })
        .onAppear((): void => {
          this.syncTitleScrollEffect()
        })
      }
      .width('100%').height('100%').backgroundColor(AppColors.bg)

      PanelNavBar({ title: '设置', scrollEffectProgress: this.titleScrollEffectProgress })
        .width('100%').position({ x: 0, y: 0 })
    }
    .width('100%').height('100%')
  }

  // ==================== 各分组内容 ====================

  /** 「外观」组：主题 + 字体大小，最常调的两项放首屏。 */
  @Builder
  appearanceContent() {
    Column() {
      Row() {
        ForEach(THEME_OPTIONS, (theme: ThemeOption) => {
          this.ThemeCard(theme)
        }, (theme: ThemeOption) => theme.name)
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)

    SettingGroupDivider()

    SettingPickerRow({
      iconRes: $r('app.media.settings_font_size'), iconColor: SettingsIconColors.fontSize, label: '字体大小',
      badgeText: this.fontSizeBadge(),
      onAction: () => {
        routerStore.navigateActivity(Screen.fontSizeSettings())
      }
    })
  }

  /** 「阅读」组：决定帖子怎么读（结构 → 翻页 → 预取 → 续读）。 */
  @Builder
  readingContent() {
    SettingPickerRow({
      iconRes: $r('app.media.settings_thread_tree'), iconColor: SettingsIconColors.threadRender, label: '帖子阅读样式',
      badgeText: this.threadRenderLabel(this.threadRenderMode),
      onAction: () => {
        this.showThreadRenderPicker()
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_thread_tree'), iconColor: SettingsIconColors.threadRender,
      label: '弹窗查看引用楼层',
      isOn: this.quoteDialogEnabled,
      subtitle: this.quoteDialogHint(),
      onChange: (v: boolean) => {
        if (v === this.quoteDialogEnabled) {
          return
        }
        this.quoteDialogEnabled = v
        appStore.settingsStore.setQuoteDialogEnabled(v)
      }
    })

    SettingGroupDivider()

    SettingPickerRow({
      iconRes: $r('app.media.settings_thread_navigation'), iconColor: SettingsIconColors.threadNavigation,
      label: '帖子楼层导航',
      badgeText: this.threadNavLabel(this.threadNavMode),
      subtitle: this.threadNavHint(),
      isEnabled: this.canUseThreadNav(),
      onAction: () => {
        this.showThreadNavPicker()
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_thread_navigation'), iconColor: SettingsIconColors.threadNavigation,
      label: '左右滑动翻页',
      isOn: this.swipePageEnabled,
      subtitle: this.swipePageHint(),
      isEnabled: this.canUseSwipePage(),
      onChange: (v: boolean) => {
        if (!this.canUseSwipePage()) {
          return
        }
        if (v === this.swipePageEnabled) {
          return
        }
        this.swipePageEnabled = v
        appStore.settingsStore.setSwipePageEnabled(v)
      }
    })

    SettingGroupDivider()

    SettingPickerRow({
      iconRes: $r('app.media.settings_page_prefetch'), iconColor: SettingsIconColors.pagePrefetch, label: '预加载页数',
      badgeText: this.prefetchPageLabel(this.prefetchPageCount),
      subtitle: this.prefetchHint(),
      onAction: () => {
        this.showPrefetchPagePicker()
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_reading_progress'), iconColor: SettingsIconColors.readingProgress,
      label: '记录阅读进度',
      isOn: this.progressEnabled,
      onChange: (v: boolean) => {
        if (v === this.progressEnabled) {
          return
        }
        this.progressEnabled = v
        appStore.settingsStore.setRecordReadingProgress(v)
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_reading_progress'), iconColor: SettingsIconColors.readingProgress,
      label: '自动恢复阅读位置',
      isOn: this.autoResumeReading,
      subtitle: this.autoResumeHint(),
      isEnabled: this.canAutoResume(),
      onChange: (v: boolean) => {
        if (!this.canAutoResume()) {
          return
        }
        if (v === this.autoResumeReading) {
          return
        }
        this.autoResumeReading = v
        appStore.settingsStore.setAutoResumeReading(v)
      }
    })
  }

  /** 「显示与加载」组：先定加载策略，再定显示什么（三个与图片/正文显示相关的项相邻）。 */
  @Builder
  displayContent() {
    SettingPickerRow({
      iconRes: $r('app.media.settings_image_loading'), iconColor: SettingsIconColors.imageLoading, label: '图片加载模式',
      badgeText: this.imageStrategyLabel(this.imageLoadStrategy),
      onAction: () => {
        this.showImageStrategyPicker()
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_topic_preview'), iconColor: SettingsIconColors.topicPreview,
      label: '显示帖子预览图',
      isOn: this.showTopicPreview,
      subtitle: this.topicPreviewHint(),
      isEnabled: this.canShowTopicPreview(),
      onChange: (v: boolean) => {
        if (!this.canShowTopicPreview()) {
          return
        }
        if (v === this.showTopicPreview) {
          return
        }
        this.showTopicPreview = v
        appStore.settingsStore.setShowTopicPreview(v)
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_signature'), iconColor: SettingsIconColors.signature, label: '显示签名',
      isOn: this.showSignature,
      onChange: (v: boolean) => {
        if (v === this.showSignature) {
          return
        }
        this.showSignature = v
        appStore.settingsStore.setShowSignature(v)
      }
    })
  }

  /** 「内容过滤」组：设置一次就长期生效的屏蔽管理。 */
  @Builder
  filterContent() {
    SettingRow({
      iconRes: $r('app.media.settings_blacklist'), iconColor: SettingsIconColors.blacklist, label: '黑名单管理',
      onAction: () => {
        routerStore.navigateActivity(Screen.blacklist())
      }
    })

    SettingGroupDivider()

    SettingRow({
      iconRes: $r('app.media.settings_user_notes'), iconColor: SettingsIconColors.userNotes, label: '用户备注',
      onAction: () => {
        routerStore.navigateActivity(Screen.notes())
      }
    })

    SettingGroupDivider()

    SettingRow({
      iconRes: $r('app.media.settings_keyword_filter'), iconColor: SettingsIconColors.keywordFilter, label: '关键词屏蔽',
      onAction: () => {
        routerStore.navigateActivity(Screen.filterKeywords())
      }
    })
  }

  /** 「智能与语音」组：内容消费侧的助手能力。 */
  @Builder
  assistantContent() {
    SettingPickerRow({
      iconRes: $r('app.media.settings_ai_config'), iconColor: SettingsIconColors.aiConfig, label: 'AI 配置',
      badgeText: this.aiProviderBadge,
      onAction: () => {
        routerStore.navigateActivity(Screen.aiSettings())
      }
    })

    SettingGroupDivider()

    SettingRow({
      iconRes: $r('app.media.settings_tts'), iconColor: SettingsIconColors.tts, label: '语音朗读',
      onAction: () => {
        routerStore.navigateActivity(Screen.ttsSettings())
      }
    })
  }

  /** 「交互与设备」组：感知与本机行为（持握识别、外链打开方式、视频播放策略）。 */
  @Builder
  deviceContent() {
    SettingToggleRow({
      iconRes: $r('app.media.settings_smart_grip'), iconColor: SettingsIconColors.smartGrip, label: '智感握姿',
      isOn: this.gripEnabled,
      onChange: (v: boolean) => {
        if (v === this.gripEnabled) {
          return
        }
        this.gripEnabled = v
        appStore.settingsStore.setSmartGrip(v)
      }
    })
    SettingGroupDivider()
    SettingToggleRow({
      iconRes: $r('app.media.settings_smart_grip'), iconColor: SettingsIconColors.smartGrip,
      label: '功能键靠左', isOn: this.manualLeft,
      subtitle: this.manualLeftHint(),
      isEnabled: this.canManualGripSide(),
      onChange: (left: boolean): void => {
        if (!this.canManualGripSide()) {
          return
        }
        if (left === this.manualLeft) {
          return
        }
        this.manualLeft = left
        appStore.settingsStore.setManualLeft(left)
      }
    })

    SettingGroupDivider()

    SettingToggleRow({
      iconRes: $r('app.media.settings_internal_browser'), iconColor: SettingsIconColors.internalBrowser,
      label: '内置网页浏览',
      isOn: this.useInternalWebView,
      onChange: (v: boolean) => {
        if (v === this.useInternalWebView) {
          return
        }
        this.useInternalWebView = v
        appStore.settingsStore.setUseInternalWebView(v)
      }
    })

    SettingGroupDivider()

    /* 与播放器右上角喇叭按钮同源：两边都写 `videoMuted`，任一处切换这里与播放器都会同步。 */
    SettingToggleRow({
      iconRes: $r('app.media.icon_volume_off'), iconColor: SettingsIconColors.videoMuted, label: '视频默认静音',
      isOn: this.videoMuted,
      onChange: (v: boolean) => {
        /*
         * videoMuted 直接由 @StorageProp 驱动（与播放器喇叭按钮共享 Storage），不设 @State 镜像。
         * 同值早退只能比较当前显示值 this.videoMuted（即 Storage 旧值），不能比较
         * appStore.settings.videoMuted：若 state 与 Storage 短暂不一致（如旧数据残留），
         * state=false 会拦截 v=false 的恢复写入，导致开关卡死且播放器继续静音。
         */
        if (v === this.videoMuted) {
          return
        }
        appStore.settingsStore.setVideoMuted(v)
      }
    })
  }

  /** 「数据与存储」组：数据治理与占用清理相邻，不再被其它项隔开。 */
  @Builder
  storageContent() {
    SettingRow({
      iconRes: $r('app.media.settings_data_management'), iconColor: SettingsIconColors.dataManagement,
      label: '数据管理',
      badge: this.migrationStatus === 'partial' || this.migrationStatus === 'failed' ? '!' : '',
      onAction: () => {
        routerStore.navigateActivity(Screen.dataManagement())
      }
    })

    SettingGroupDivider()

    SettingPickerRow({
      iconRes: $r('app.media.settings_clear_cache'), iconColor: SettingsIconColors.clearCache, label: '清除缓存',
      badgeText: this.cacheSizeText,
      onAction: () => {
        this.clearCacheDialogController?.open()
      }
    })
  }

  /** 「账号」组：随账号走的自动化与凭证迁移。 */
  @Builder
  accountContent() {
    SettingToggleRow({
      iconRes: $r('app.media.settings_auto_checkin'), iconColor: SettingsIconColors.autoCheckin, label: '自动签到',
      isOn: this.autoCheckin,
      onChange: (v: boolean) => {
        if (v === this.autoCheckin) {
          return
        }
        this.autoCheckin = v
        appStore.settingsStore.setAutoCheckin(v)
      }
    })

    SettingGroupDivider()

    SettingRow({
      iconRes: $r('app.media.settings_credential_export'), iconColor: SettingsIconColors.credentialExport,
      label: '导出账号凭证',
      onAction: () => {
        this.handleExport()
      }
    })
  }

  /** 「高级」组：放在最底部，避免普通用户误触。 */
  @Builder
  advancedContent() {
    SettingToggleRow({
      iconRes: $r('app.media.settings_debug_mode'), iconColor: SettingsIconColors.debugMode, label: '调试模式',
      isOn: this.debugMode,
      onChange: (v: boolean) => {
        if (v === this.debugMode) {
          return
        }
        this.debugMode = v
        appStore.settingsStore.setDebugMode(v)
      }
    })
  }

  /** 退出登录：危险动作独立成块（不渲染组标题），与普通工具项分开。 */
  @Builder
  logoutContent() {
    SettingDangerRow({
      iconRes: $r('app.media.settings_logout'),
      label: '退出登录',
      onAction: () => {
        this.logoutDialogController?.open()
      }
    })
  }

  @Builder
  ThemeCard(theme: ThemeOption) {
    Column() {
      Stack() {
        if (theme.name === 'system') {
          Column() {
            Stack() {
              Column() {
                Row().width('80%').height(3).backgroundColor('#C08A4A').borderRadius(2)
                Row().width('60%').height(3).backgroundColor('#3E2A1D').borderRadius(2).opacity(0.5).margin({ top: 5 })
                Row().width('45%').height(3).backgroundColor('#3E2A1D').borderRadius(2).opacity(0.25).margin({ top: 4 })
              }
              .padding(8).alignItems(HorizontalAlign.Start).width('100%')
            }
            .width('100%').layoutWeight(1).backgroundColor('#FEFAF6')

            Stack() {
              Column() {
                Row().width('80%').height(3).backgroundColor('#D4A85A').borderRadius(2)
                Row().width('60%').height(3).backgroundColor('#EAE2D8').borderRadius(2).opacity(0.5).margin({ top: 5 })
                Row().width('45%').height(3).backgroundColor('#EAE2D8').borderRadius(2).opacity(0.25).margin({ top: 4 })
              }
              .padding(8).alignItems(HorizontalAlign.Start).width('100%')
            }
            .width('100%').layoutWeight(1).backgroundColor('#1A1A1E')
          }
          .width('100%').height('100%')
        } else {
          Column() {
            Row().width('100%').height(2).backgroundColor(theme.primaryColor)
            Column() {
              Row().width('55%').height(3).backgroundColor(theme.textColor).borderRadius(2).opacity(0.55)
              Row().width('35%').height(3).backgroundColor(theme.textColor).borderRadius(2).opacity(0.25).margin({ top: 5 })
              Row().width('70%').height(3).backgroundColor(theme.textColor).borderRadius(2).opacity(0.35).margin({ top: 5 })
              Row().width('45%').height(3).backgroundColor(theme.textColor).borderRadius(2).opacity(0.15).margin({ top: 5 })
            }
            .padding(8).alignItems(HorizontalAlign.Start).width('100%')
          }
          .width('100%').height('100%').backgroundColor(theme.bgColor)
        }
      }
      .width('100%').height(90).borderRadius(8)
      .clip(true)
      .border({
        width: this.themeName === theme.name ? 2 : 1,
        color: this.themeName === theme.name ? AppColors.primary : AppColors.separator
      })

      Row() {
        Text(theme.label).fontSize(13).fontColor(AppColors.textPrimary).fontWeight(FontWeight.Medium)
        Blank()
        if (this.themeName === theme.name) {
          Image($r('app.media.icon_check')).width(14).height(14).fillColor(AppColors.primary)
        } else {
          Stack().width(14).height(14).borderRadius(7).border({ width: 1.5, color: AppColors.separator })
        }
      }
      .width('100%').margin({ top: 8 })
    }
    .layoutWeight(1)
    .margin({ left: 4, right: 4 })
    .padding(8)
    .backgroundColor(AppColors.bgSecondary)
    .borderRadius(10)
    .onClick(() => {
      if (theme.name !== this.themeName) {
        appStore.settingsStore.setTheme(theme.name)
      }
    })
  }
}
