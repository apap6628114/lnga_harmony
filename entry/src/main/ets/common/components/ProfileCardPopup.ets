import { appStore } from '../../store/AppStore'
import { routerStore, Screen } from '../../store/RouterStore'
import { ProfileData, AdminForumsData } from '../../model/User'
import { AppColors } from '../constants/Constants'
import { formatTime, fmtNum, formatMoney, escHtml, getAvatarUrl } from '../utils/Utils'
import { unescapeHtml } from '../../parser/_shared/HtmlEntityCodec'
import { Avatar } from './Avatar'
import { CustomContentDialog } from '@kit.ArkUI'
import { NoteEditorContent } from '../dialogs/Dialogs'
import { AiTaskPickerContent } from '../dialogs/AiTaskPickerContent'
import { PageScope } from '../concurrency/PageScope'
import { openImageViewer } from '../utils/LinkUtils'

import { followUser } from '../../service/api/FollowApi'
import { ApiResult } from '../../model/NgaApiResults'
import { getActiveAiValidationMessage } from '../../service/ai/ActiveAiService'
import { AiAgentPreset, PRESET_ENTRY_USER } from '../../model/AiAgentPreset'
import { normalizeMuteTimeDisplay } from '../../parser/MuteParser'
import { UIMaterialManager } from '../managers/UIMaterialManager'
import { closeAllActiveQuoteDialogs } from '../dialogs/QuotedFloorDialog'

@Component
export struct ProfileCardPopup {
  @Prop @Watch('onTargetUidChange') targetUid: string = ''
  @Prop currentBreakpoint: string = 'sm'
  @State profile: ProfileData | null = null
  @State isLoading: boolean = true
  @State hasError: boolean = false
  @StorageProp('profileVersion') @Watch('onProfileVersionChange') profileVersion: number = 0
  /** 黑名单变更版本号。 */
  @StorageProp('blacklistVersion') @Watch('onBlacklistVersionChange') blacklistVersion: number = 0
  /** 当前资料卡用户是否已被屏蔽。 */
  @State isProfileBlacklisted: boolean = false
  /** 当前登录用户是否已关注资料卡用户。 */
  @State isFollowing: boolean = false
  /** 关注/取消关注请求是否进行中（防重复提交）。 */
  @State followLoading: boolean = false
  onClose: () => void = () => {}
  /** 卡片入口可用的 AI 任务（用于选择弹窗）。 */
  @State aiTasks: AiAgentPreset[] = []
  /** AI 任务选择弹窗控制器。 */
  aiTaskDialogController?: CustomDialogController
  noteDialogController?: CustomDialogController
  @State isAnalyzing: boolean = false
  /** 备注弹窗的备注输入（供 CustomContentDialog 内容构件双向绑定）。 */
  @State noteDialogText: string = ''
  /** 组件存活会话作用域，驱动异步回调的存活与代际校验。 */
  private scope: PageScope = new PageScope()

  /** 备注弹窗的自定义内容。 */
  @Builder
  noteEditorContent() {
    NoteEditorContent({
      noteText: this.noteDialogText,
      userName: this.profile ? this.profile.userName : '',
      onNoteChange: (value: string): void => { this.noteDialogText = value }
    })
  }

  /** 组件消失时结束会话，使未完成的异步回调失效。 */
  aboutToDisappear(): void {
    this.aiTaskDialogController = undefined
    this.scope.end()
  }

  /**
   * 打开 AI 任务选择（用户卡片入口）。
   */
  private startAnalysis(): void {
    if (this.isAnalyzing) {
      return
    }
    const aiValidationMessage: string = getActiveAiValidationMessage()
    if (aiValidationMessage.length > 0) {
      appStore.showToast(aiValidationMessage)
      return
    }
    const tasks: AiAgentPreset[] = appStore.settingsStore.listAiPresetsByEntry(PRESET_ENTRY_USER)
    if (tasks.length === 0) {
      this.launchAiTask(null, 'AI 助手')
      return
    }
    if (tasks.length === 1) {
      this.launchAiTask(tasks[0], tasks[0].name)
      return
    }
    const next: AiAgentPreset[] = []
    for (let i: number = 0; i < tasks.length; i++) {
      next.push(tasks[i])
    }
    this.aiTasks = next
    this.aiTaskDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.nestedScrim,
      builder: CustomContentDialog({
        primaryTitle: '选择 AI 任务',
        contentBuilder: (): void => { this.aiTaskContent() },
        buttons: [{ value: '取消' }]
      }),
      autoCancel: true
    })
    this.aiTaskDialogController.open()
    this.isAnalyzing = false
  }

  /**
   * 启动一个 AI 任务。
   *
   * @param preset - 任务（null 表示自由对话）
   * @param title - 导航栏标题
   */
  private launchAiTask(preset: AiAgentPreset | null, title: string): void {
    const userName: string = this.profile !== null ? this.profile.userName : ''
    // AI 对话是独立页面：本入口在 pushUrl 前主动关闭引用弹窗栈（MainPage.onPageHide 含切后台语义，不能兜底关闭）。
    closeAllActiveQuoteDialogs()
    /*
     * 首条消息只负责「定位数据 + 交给任务」，输出结构完全由任务的系统提示词决定。
     * 旧实现在这里写死了「用户画像 / 活跃规律 / 一句话点评」三段，用户改完
     * 「用户分析」的系统提示词后，这条用户消息仍会把模型拉回旧结构，
     * 表现为「设置里保存的提示词没生效」。
     */
    const prompt: string = preset === null
      ? '请先读取当前用户（uid=' + this.targetUid + '）的资料与活跃数据并分析。'
      : '请先读取当前用户（uid=' + this.targetUid + '）的资料与活跃数据，按任务要求完成分析。'
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/ai/AiChatPage',
      params: {
        presetId: preset !== null ? preset.id : '',
        title: title,
        uid: this.targetUid,
        userName: userName,
        initialPrompt: prompt
      }
    })
    this.isAnalyzing = false
  }

  /** AI 任务选择弹窗内容（列表是共享构件，选中后启动任务的逻辑留在本组件）。 */
  @Builder
  aiTaskContent() {
    AiTaskPickerContent({
      tasks: this.aiTasks,
      onPick: (task: AiAgentPreset): void => {
        this.aiTaskDialogController?.close()
        this.launchAiTask(task, task.name)
      }
    })
  }

  private showNoteDialog(): void {
    this.noteDialogText = appStore.settingsStore.getNote(this.targetUid)
    this.noteDialogController = new CustomDialogController({
      backgroundColor: Color.Transparent,
      systemMaterial: UIMaterialManager.dialogMaterial,
      maskColor: UIMaterialManager.nestedScrim,
      builder: CustomContentDialog({
        primaryTitle: '编辑备注',
        contentBuilder: (): void => { this.noteEditorContent() },
        buttons: [
          { value: '取消' },
          {
            value: '确认',
            fontColor: AppColors.white,
            background: AppColors.primary,
            action: (): void => {
              const note: string = this.noteDialogText
              if (note.length >= 1 && note.length <= 20) {
                appStore.settingsStore.addOrUpdateNote(this.targetUid,
                  this.profile ? this.profile.userName : '', note)
                appStore.showToast('备注已保存')
              } else {
                appStore.showToast('备注需 1~20 字')
              }
            }
          }
        ]
      }),
      autoCancel: true
    })
    this.noteDialogController.open()
  }

  aboutToAppear(): void {
    this.scope.begin()
    this.onBlacklistVersionChange()
    const cached = appStore.getCachedProfile(this.targetUid)
    if (cached) {
      this.profile = cached
      this.isLoading = false
    }
    this.syncFollowState()
    appStore.ensureProfile(this.targetUid)
  }

  /** 浮层复用且目标用户变化时：重置状态并加载新用户资料。 */
  private onTargetUidChange(): void {
    this.profile = null
    this.isLoading = true
    this.hasError = false
    this.isFollowing = false
    this.onBlacklistVersionChange()
    const cached = appStore.getCachedProfile(this.targetUid)
    if (cached) {
      this.profile = cached
      this.isLoading = false
    }
    this.syncFollowState()
    appStore.ensureProfile(this.targetUid)
  }

  /** 同步当前资料卡用户的黑名单状态。 */
  private onBlacklistVersionChange(): void {
    this.isProfileBlacklisted = appStore.settingsStore.isBlacklisted(this.targetUid)
  }

  private onProfileVersionChange(): void {
    const cached = appStore.getCachedProfile(this.targetUid)
    if (cached) {
      this.profile = cached
      this.isLoading = false
      this.hasError = false
    }
    this.syncFollowState()
  }

  /** 从当前资料同步关注状态（ucp.get 的 follow 字段，服务端条件返回）。 */
  private syncFollowState(): void {
    this.isFollowing = this.profile?.follow ?? false
  }

  /**
   * 切换对资料卡用户的关注状态（乐观更新，失败回滚）。
   */
  private async toggleFollow(): Promise<void> {
    if (this.followLoading || !this.profile) {
      return
    }
    const target: boolean = !this.isFollowing
    const previous: boolean = this.isFollowing
    this.isFollowing = target
    this.followLoading = true
    try {
      const result: ApiResult = await followUser(appStore.auth.token, this.profile.uid, target)
      if (result.ok) {
        this.profile.follow = target
        appStore.showToast(target ? '已关注' : '已取消关注')
        appStore.invalidateProfile(this.profile.uid)
      } else {
        this.isFollowing = previous
        appStore.showToast(result.error || '操作失败')
      }
    } catch (e) {
      this.isFollowing = previous
      appStore.showToast('操作失败')
    }
    this.followLoading = false
  }

  private navigateProfile(uid: string): void {
    // 资料页是活动栈新页面（真正离页）：先关闭引用弹窗栈，避免弹窗与遮罩深度跨页残留。
    closeAllActiveQuoteDialogs()
    this.onClose()
    routerStore.navigateActivity(Screen.profile(uid))
  }

  private navigateAuthorPosts(uid: string, name: string, searchpost: boolean): void {
    // 主题列表是活动栈新页面（真正离页）：先关闭引用弹窗栈。
    closeAllActiveQuoteDialogs()
    this.onClose()
    routerStore.navigateActivity(Screen.topicList(
      name + (searchpost ? '的回帖' : '的帖子'), -1, uid, '', searchpost ? '1' : ''
    ))
  }

  /**
   * 使用帖子图片预览器展示用户头像。
   *
   * @param profile - 当前资料卡的用户资料
   */
  private openAvatarImage(profile: ProfileData): void {
    const avatarUrl: string = getAvatarUrl(profile.avatarUrl, profile.uid)
    if (avatarUrl.length === 0) return
    openImageViewer([avatarUrl], 0)
  }

  private joinForumNames(forums: AdminForumsData[]): string {
    const names: string[] = []
    for (let i = 0; i < forums.length; i++) {
      names.push(forums[i].forumName)
    }
    return names.join(', ')
  }

  private joinTitleHonor(title: string, honor: string): string {
    const parts: string[] = []
    if (title && title.length > 0) parts.push(title)
    if (honor && honor.length > 0) parts.push(honor)
    return parts.join(' · ')
  }

  build() {
    Column() {
      if (this.isLoading) {
        this.LoadingContent()
      } else if (this.hasError) {
        this.ErrorContent()
      } else if (this.profile) {
        this.ProfileContent(this.profile!)
      }
    }
    // 形状与材质都由承载它的官方气泡承担：`CustomPopupOptions` 的 `radius: 14` 给圆角、
    // `systemMaterial`（`popupMaterial`）给背板材质。这里不再自绘玻璃与裁剪——内容层再叠
    // 不透明填充或二次模糊，都会盖住 / 糊掉背板材质（同一视觉层不叠两种材质）。
    .width('100%')
  }

  @Builder
  LoadingContent() {
    Column() {
      LoadingProgress().width(20).height(20).color(UIMaterialManager.adaptiveSecondaryForeground)
      Text('加载中...').fontSize(14).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
        .margin({ top: 8 })
    }
    .width('100%')
    .padding(32)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  ErrorContent() {
    Column() {
      Text('获取用户信息失败').fontSize(14)
        .fontColor(UIMaterialManager.adaptiveSecondaryForeground)
    }
    .width('100%')
    .padding(32)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  ProfileContent(profile: ProfileData) {
    Column() {
      Row() {
        Avatar({ avatar: profile.avatarUrl, uid: profile.uid, name: profile.userName, avatarSize: 50 })
          .onClick((): void => {
            this.openAvatarImage(profile)
          })

        Column() {
          Row() {
            Text(unescapeHtml(profile.userName))
              .fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppColors.textPrimary)
              /* 资料卡内的用户名/UID 长按进入系统文本选择（与正文同一契约，`Text.copyOption`
                 默认 `None`）。这两处不额外绑定 onClick：`copyOption` 生效后 `Text` 自身会监听
                 点击（用于退出选择态），再叠一层点击复制会与它抢同一条触点；气泡内容区也没有
                 父级 onClick，长按选择与 `CustomPopupOptions.autoCancel` 的「点击外部关闭」
                 互不干扰。`draggable(false)`：`copyOption` 非 None 时系统默认「选中文字可拖拽」，
                 关掉以免在浮层里多一条拖拽通道。 */
              .copyOption(CopyOptions.LocalDevice)
              .draggable(false)
            if (profile.group && profile.group.length > 0) {
              Text(unescapeHtml(profile.group))
                .fontSize(10).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
                .backgroundColor(AppColors.bgSecondary).borderRadius(4)
                .padding({ left: 5, right: 5, top: 2, bottom: 2 }).margin({ left: 6 })
            }
            if (profile.muteTime && profile.muteTime.length > 0) {
              Text('禁言中')
                .fontSize(10).fontColor(AppColors.white)
                .backgroundColor(AppColors.destructive).borderRadius(4)
                .padding({ left: 5, right: 5, top: 2, bottom: 2 }).margin({ left: 4 })
            }
          }
          .alignItems(VerticalAlign.Center)

          if (profile.title || profile.honor) {
            Text(unescapeHtml(this.joinTitleHonor(profile.title, profile.honor)))
              .fontSize(12).fontColor(UIMaterialManager.adaptiveSecondaryForeground).margin({ top: 3 })
              /* 头衔/荣誉与用户名同属资料字段，无点击：可长按选字复制。 */
              .copyOption(CopyOptions.LocalDevice)
              .draggable(false)
          }

          Text(`UID: ${escHtml(profile.uid)}`)
            .fontSize(11).fontColor(UIMaterialManager.adaptiveSecondaryForeground).margin({ top: 3 })
            /* UID 同用户名：长按进入文本选择，可只选数字片段复制。 */
            .copyOption(CopyOptions.LocalDevice)
            .draggable(false)

          if (appStore.settingsStore.getNote(profile.uid).length > 0) {
            Text('备注: ' + appStore.settingsStore.getNote(profile.uid))
              /* 资料卡承载在系统材质气泡上：备注强调色改用系统 warning，不用应用实底暖色。 */
              .fontSize(11).fontColor($r('sys.color.warning')).margin({ top: 2 })
              /* 本地备注无编辑入口（编辑在底部动作栏），可长按选字复制。 */
              .copyOption(CopyOptions.LocalDevice)
              .draggable(false)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 12 })
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16 })
      .alignItems(VerticalAlign.Center)

      if (Number(profile.posts) || (profile.likeCount ?? '').length > 0 || Number(profile.rvrc) || Number(profile.money)) {
        Row() {
          if (Number(profile.posts)) {
            this.StatItem(fmtNum(profile.posts), '发帖')
          }
          this.StatItem(fmtNum(profile.likeCount ?? ''), '获赞')
          if (Number(profile.rvrc)) {
            // 威望按官方 App 口径展示 rvrc（ucp.get 实测 rvrc 与 fame 恒等；
            // App 作者信息条「威望」列与威望页均显示 rvrc 直接值）
            this.StatItem(fmtNum(profile.rvrc), '威望')
          }
          if (Number(profile.money)) {
            this.StatItem(formatMoney(profile.money), '金钱')
          }
        }
        .width('100%')
        .borderRadius(8)
        .padding(6)
        .margin({ top: 12 })
        // 材质背板之上的内容层：不做背景模糊（系统材质已经糊过背景），只留半透明填充与描边
        .attributeModifier(UIMaterialManager.dialogFieldMaterial)
      }

      Column() {
        this.DetailRows(profile)

        if (profile.sign && profile.sign.length > 0) {
          Text(unescapeHtml(profile.sign))
            .fontSize(12).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
            .margin({ top: 8 })
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            /* 资料卡签名预览是纯 Text（个人页签名走 `BBCodeContentView` 已覆盖跨节点选择）：
               与 `PostItem` 折叠态签名预览同一契约，可长按选字复制可见部分。 */
            .copyOption(CopyOptions.LocalDevice)
            .draggable(false)
        }
      }
      .padding({ left: 16, right: 16 })
      .width('100%')

      Row() {
        Text('帖子').fontSize(12).fontColor(AppColors.primary).layoutWeight(1).textAlign(TextAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .onClick(() => this.navigateAuthorPosts(profile.uid, profile.userName, false))
        Divider().vertical(true).height(16).alignSelf(ItemAlign.Center).color(AppColors.separator)
        Text('回帖').fontSize(12).fontColor(AppColors.primary).layoutWeight(1).textAlign(TextAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .onClick(() => this.navigateAuthorPosts(profile.uid, profile.userName, true))
        Divider().vertical(true).height(16).alignSelf(ItemAlign.Center).color(AppColors.separator)
        Text(appStore.settingsStore.getNote(profile.uid).length > 0 ? '编辑备注' : '备注')
          .fontSize(12)
          .fontColor(AppColors.primary)
          .layoutWeight(1).textAlign(TextAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .onClick(() => { this.showNoteDialog() })
        Divider().vertical(true).height(16).alignSelf(ItemAlign.Center).color(AppColors.separator)
        Text(this.isAnalyzing ? '分析中...' : '查成分')
          .fontSize(12)
          .fontColor(this.isAnalyzing ? AppColors.textTertiary : AppColors.primary)
          .layoutWeight(1).textAlign(TextAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .onClick(() => { this.startAnalysis() })
        if (profile.uid !== appStore.auth.uid) {
          Divider().vertical(true).height(16).alignSelf(ItemAlign.Center).color(AppColors.separator)
          Text(this.isFollowing ? '已关注' : '关注')
            .fontSize(12)
            .fontColor(this.isFollowing ? AppColors.primary : AppColors.textPrimary)
            .layoutWeight(1).textAlign(TextAlign.Center)
            .padding({ top: 10, bottom: 10 })
            .enabled(!this.followLoading)
            .onClick(() => { this.toggleFollow() })
          Divider().vertical(true).height(16).alignSelf(ItemAlign.Center).color(AppColors.separator)
          Text(this.isProfileBlacklisted ? '取消屏蔽' : '屏蔽')
            .fontSize(12)
            .fontColor(this.isProfileBlacklisted ?
              AppColors.textPrimary : AppColors.destructive)
            .layoutWeight(1).textAlign(TextAlign.Center)
            .padding({ top: 10, bottom: 10 })
            .onClick(() => {
              if (this.isProfileBlacklisted) {
                if (appStore.settingsStore.removeBlacklist(profile.uid)) {
                  appStore.showToast('已取消屏蔽')
                }
              } else if (appStore.settingsStore.addBlacklist({
                userId: profile.uid,
                nickName: profile.userName || `User${profile.uid}`
              })) {
                appStore.showToast('已加入黑名单')
              }
            })
        }
      }
      .width('100%')
      .border({ width: { top: 0.5 }, color: AppColors.separator })
      .margin({ top: 8 })

      if (this.isAnalyzing) {
        Row() {
          LoadingProgress().width(16).height(16).color(AppColors.primary)
          Text('正在获取发言记录...').fontSize(12)
            .fontColor(UIMaterialManager.adaptiveSecondaryForeground).margin({ left: 8 })
        }
        .width('100%')
        .padding(12)
        .justifyContent(FlexAlign.Center)
        .border({ width: { top: 0.5 }, color: AppColors.separator })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: 0 })
  }

  @Builder
  StatItem(value: string, label: string) {
    Column() {
      Text(value).fontSize(13).fontWeight(FontWeight.Medium).fontColor(UIMaterialManager.adaptiveForeground)
      Text(label).fontSize(10).fontColor(UIMaterialManager.adaptiveSecondaryForeground).margin({ top: 1 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  DetailRows(profile: ProfileData) {
    Column() {
      if (profile.muteTime && profile.muteTime.length > 0) {
        Row() {
          Text('禁言至').fontSize(12).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
          Text(normalizeMuteTimeDisplay(profile.muteTime))
            .fontSize(12).fontColor(AppColors.destructive).fontWeight(FontWeight.Medium)
            .layoutWeight(1).textAlign(TextAlign.End)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .padding({ top: 5, bottom: 5 })
      }
      if (profile.regdate) {
        this.DetailRow('注册日期', formatTime(Number(profile.regdate)))
      }
      if (profile.ipLoc) {
        this.DetailRow('IP属地', profile.ipLoc)
      }
      if (profile.followNum && Number(profile.followNum) > 0) {
        this.DetailRow('关注', profile.followNum)
      }
      if (profile.followByNum && Number(profile.followByNum) > 0) {
        this.DetailRow('被关注', profile.followByNum)
      }
      if (profile.adminForums && profile.adminForums.length > 0) {
        this.DetailRow('管理版面', this.joinForumNames(profile.adminForums))
      }
    }
    .width('100%')
    .margin({ top: 4 })
  }

  @Builder
  DetailRow(label: string, value: string) {
    Row() {
      Text(label).fontSize(12).fontColor(UIMaterialManager.adaptiveSecondaryForeground)
      Text(unescapeHtml(value)).fontSize(12).fontColor(AppColors.textPrimary).fontWeight(FontWeight.Medium)
        .layoutWeight(1).textAlign(TextAlign.End).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }
}
