/**
 * AppStorage key 常量集中注册。
 *
 * 所有跨组件共享的 AppStorage 键名在此统一声明，避免字面量散落导致拼写漂移。
 * 各处 `AppStorage.setOrCreate` / `AppStorage.get<...>` 引用本常量。
 *
 * 例外：`@StorageProp` 的装饰器参数目前一律写字面量（装饰器参数须为编译期字面量，无法引用
 * 导入的常量），因此 `@StorageProp('xxx')` 与本文件的常量是**手工对齐**的关系——改名时必须
 * 连字面量一起搜。
 *
 * 注意：key 的字符串值必须与历史字面量完全一致，否则破坏持久化数据兼容性。
 */

/** 状态栏高度（vp），由 EntryAbility 写入 */
export const KEY_STATUS_BAR_HEIGHT: string = 'statusBarHeight'

/** 导航栏高度（vp），由 EntryAbility 写入 */
export const KEY_NAV_BAR_HEIGHT: string = 'navBarHeight'

/** 当前断点：sm/md/lg，由 EntryAbility 写入 */
export const KEY_CURRENT_BREAKPOINT: string = 'currentBreakpoint'

/**
 * 当前窗口宽度（vp，取整），由 EntryAbility 在窗口尺寸变化时随断点一并写入。
 * 供需要按窗口收敛尺寸的场景使用（半模态面板宽度的收敛见 `SheetWidthConstants`）。
 */
export const KEY_WINDOW_WIDTH_VP: string = 'windowWidthVp'

/** 主题名：system/light/dark */
export const KEY_THEME_NAME: string = 'themeName'

/** 生效的色彩模式：light/dark */
export const KEY_EFFECTIVE_COLOR_MODE: string = 'effectiveColorMode'

/**
 * 系统真实颜色模式：light/dark（与应用生效模式不同——应用固定 light/dark 主题时
 * 两者不一致）。由 EntryAbility 维护：onCreate 初始化 +
 * onSystemConfigurationUpdated 系统级订阅实时更新，主题跟随系统时使用。
 */
export const KEY_SYSTEM_COLOR_MODE: string = 'systemColorMode'

/** 图片加载策略（参见 ImageLoadStrategy） */
export const KEY_IMAGE_LOAD_STRATEGY: string = 'imageLoadStrategy'

/** 是否在主题列表卡片显示帖子预览图（首帖附件缩略图；受图片加载模式约束） */
export const KEY_SHOW_TOPIC_PREVIEW: string = 'showTopicPreview'

/** 视频是否默认静音 */
export const KEY_VIDEO_MUTED: string = 'videoMuted'

/** 是否显示签名 */
export const KEY_SHOW_SIGNATURE: string = 'showSignature'

/** 未读通知数 */
export const KEY_UNREAD_NOTI_COUNT: string = 'unreadNotiCount'

/** 未读私信通知数 */
export const KEY_UNREAD_MESSAGE_COUNT: string = 'unreadMessageCount'

/** 未读关注动态数 */
export const KEY_UNREAD_ACTIVITY_COUNT: string = 'unreadActivityCount'

/** 通知缓存版本号（变更时 +1 触发页面刷新） */
export const KEY_NOTIFICATION_VERSION: string = 'notificationVersion'

/** 关注动态缓存版本号（数据变化时 +1 触发页面刷新） */
export const KEY_ACTIVITY_VERSION: string = 'activityVersion'

/** 私信会话列表版本号（详情页关闭时 +1，驱动通知面板私信 Tab 静默刷新） */
export const KEY_MESSAGE_VERSION: string = 'messageVersion'

/** 浏览历史版本号（变更时 +1 触发 @Watch） */
export const KEY_BROWSE_HISTORY_VERSION: string = 'browseHistoryVersion'

/** 分类缓存版本号（变更时 +1 触发 @Watch） */
export const KEY_CAT_VERSION: string = 'catVersion'

/** 收藏板块版本号（变更时 +1 触发 @Watch） */
export const KEY_FAV_VERSION: string = 'favVersion'

/** 主题收藏夹列表版本号（变更时 +1 触发 @Watch）。 */
export const KEY_FAVORITE_FOLDER_VERSION: string = 'favoriteFolderVersion'

/** 主题与收藏夹成员关系版本号（变更时 +1 触发 @Watch）。 */
export const KEY_FAVORITE_TOPIC_VERSION: string = 'favoriteTopicVersion'

/** 黑名单版本号（变更时 +1，触发列表与帖子内容实时刷新）。 */
export const KEY_BLACKLIST_VERSION: string = 'blacklistVersion'

/** 个人主页缓存版本号（变更时 +1 触发 @Watch） */
export const KEY_PROFILE_VERSION: string = 'profileVersion'

/** AI 配置版本号（变更时 +1 触发 @Watch） */
export const KEY_AI_CONFIG_VERSION: string = 'aiConfigVersion'

/** 网络变更版本号（wifi/cellular 切换时 +1，触发图片重载） */
export const KEY_NETWORK_CHANGE_VERSION: string = 'networkChangeVersion'

/** 调试模式：true 时输出额外诊断信息 */
export const KEY_DEBUG_MODE: string = 'nga_debugMode'

/** 内置网页浏览：true 时没有可用 App Linking 应用的 URL 在应用内 WebView 打开 */
export const KEY_USE_INTERNAL_WEBVIEW: string = 'useInternalWebView'

/** 保存帖子版本号（保存/删除/导入时 +1 触发 @Watch） */
export const KEY_SAVED_THREAD_VERSION: string = 'savedThreadVersion'

/** 帖子内容字体大小（vp），默认为 15 */
export const KEY_CONTENT_FONT_SIZE: string = 'contentFontSize'

/** 帖子列表字体大小（vp），默认为 15 */
export const KEY_TOPIC_FONT_SIZE: string = 'topicFontSize'

/** 跟踪帖子列表版本号（新增/移除/检查到更新时 +1 触发 @Watch） */
export const KEY_TRACKED_THREAD_VERSION: string = 'trackedThreadVersion'

/** 有未读更新的跟踪帖子数（「跟踪」Tab 角标与入口铃铛合并计数） */
export const KEY_UNREAD_TRACK_COUNT: string = 'unreadTrackCount'

/**
 * 列堆栈占比模式开关：激活时在列顶部显示占比读数条、在列交接显示拖动把手。
 *
 * **纯内存态，不落盘**：它是一个"正在调整布局"的临时模式，冷启动或重新登录都从关闭开始
 * （占比本身照常持久化，见下面三个键）。只控制把手与读数是否显示，不影响占比取值。
 */
export const KEY_COLUMN_RATIO_MODE: string = 'columnRatioMode'

/** md 断点侧边栏宽度（vp）。默认 180，与改造前的固定宽度一致。 */
export const KEY_COLUMN_SIDEBAR_MD: string = 'columnSidebarWidthMd'

/** lg 断点侧边栏宽度（vp）。默认 180。 */
export const KEY_COLUMN_SIDEBAR_LG: string = 'columnSidebarWidthLg'

/** lg 断点板块列在内容区（窗口 − 侧边栏）中的占比。默认 0.4。 */
export const KEY_COLUMN_BOARD_RATIO_LG: string = 'columnBoardRatioLg'

/**
 * 凭证是否处于「降级态」：true = 本地凭证仍在，但服务端明确拒绝。
 *
 * 这是**纯内存态、不落盘**的 UI 信号：降级与否每次启动都会重新校验，
 * 持久化旧结论只会让"服务端已恢复"被陈旧状态挡住。
 *
 * 为什么走 AppStorage 而不是让组件观察 `AuthState.credentialState`：
 * `AuthState` 虽被 `@Observed` 装饰，但消费方用 `@State` 持有它时
 * **嵌套属性变化不驱动刷新**（V1 状态管理）。横幅必须用 AppStorage 键 +
 * `@StorageProp` 才能可靠地跟随状态变化。
 */
export const KEY_CREDENTIAL_DEGRADED: string = 'credentialDegraded'

/**
 * 本地数据迁移状态（`MigrationStatus` 字符串值；纯内存发布）。
 *
 * 真实源是 `v2.meta` 里的迁移报告；本键只用于让 MainPage 以 `@StorageProp` 感知
 * 「本次启动是否发生了迁移 / 是否有失败」，从而决定是否弹出一次性提醒。
 */
export const KEY_MIGRATION_STATUS: string = 'migrationStatus'

/**
 * 数据治理 UI 刷新版本号（迁移完成 / 导入导出 / 撤销 / 清理后 +1）。
 *
 * 数据管理页与设置页入口徽标用它驱动刷新，避免各页面直接轮询存储层。
 */
export const KEY_DATA_MANAGEMENT_VERSION: string = 'dataManagementVersion'

/**
 * 帖子翻页模式版本号（运行中切换 `threadNavMode` / `swipePageEnabled` 或设置加载/重置时 +1）。
 *
 * 已挂载或随后台活动栈保留的 `ThreadPanel` 以 `@StorageProp('threadPagingVersion') @Watch`
 * 监听：把当前分页窗口收敛为新模式下的当前页单页结构，避免无缝多页窗口与滑页一页一 List
 * 不变量冲突（装饰器字面量与本常量手工对齐）。
 */
export const KEY_THREAD_PAGING_VERSION: string = 'threadPagingVersion'
