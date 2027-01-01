# Thread 详情页设计约束

本文是 Thread 详情页的设计契约和故障定位依据，不是功能介绍或界面效果说明。文中的“必须”“不得”表示当前实现依赖的不变量；“当前实现”表示可以替换、但替换时必须继续满足不变量的实现选择。

当前工程的 [`targetSdkVersion` 与 `compatibleSdkVersion`](../build-profile.json5) 均为 HarmonyOS API 26。本文最初形成于 API 23，原始目标是约束连续分页、列表定位和滚动事务；API 26 新增的系统材质与标题区动态视觉属于表现层扩展，不改变原有分页和索引语义。

## 1. 文档范围与演进边界

### 1.1 本文覆盖

- 从任意页进入后向前、向后连续扩展的帖子窗口。
- 页面替换、列表重新挂载、帖子定位和旧请求失效。
- 上一页前插时的视口锚点恢复。
- pid 路由定位和正文引用的楼层弹窗。
- 固定标题区、列表初始避让以及 API 26 动态模糊/偏色的坐标关系。

帖子正文渲染、BBCode 版式、投票、回复编辑器和菜单业务不属于本文范围，除非它们改变上述契约。

### 1.2 演进分层

| 阶段 | 引入的设计 | 不得被后续阶段改变的内容 |
| --- | --- | --- |
| API 23 基线 | 连续分页窗口、零基帖子索引、`REPLACE` 后延迟定位、前插锚点事务 | 数据窗口、索引和滚动生命周期契约 |
| 引用导航扩展 | 引用头页码透传、整页定位、一次单帖兜底 | 普通分页请求和连续窗口语义 |
| API 26 视觉扩展 | 标题按钮系统材质、正文渐变模糊、标题偏色、共享滚动效果计算 | 上述全部数据和定位不变量 |

视觉实现不能成为修改分页索引、插入伪数据项或改变请求提交顺序的理由。

### 1.3 关键实现文件

| 文件 | 职责 |
| --- | --- |
| [`ThreadPanel.ets`](../entry/src/main/ets/pages/ThreadPanel.ets) | 页面生命周期、请求调度、列表定位、前插锚点、滚动协调和日志 |
| [`ThreadPaginationManager.ets`](../entry/src/main/ets/common/managers/ThreadPaginationManager.ets) | 连续页窗口、pid 去重、页码映射和预取缓存提交 |
| [`LazyDataSource.ets`](../entry/src/main/ets/common/datasource/LazyDataSource.ets) | `PostInfoDataSource` 的 ArkUI 列表变更通知 |
| [`TitleScrollEffect.ets`](../entry/src/main/ets/common/utils/TitleScrollEffect.ets) | 标题总高、重叠进度、模糊半径和空间渐变停靠点 |
| [`PanelNavBar.ets`](../entry/src/main/ets/common/components/PanelNavBar.ets) | 固定标题内容、按钮材质和偏色覆盖层 |
| [`ThreadPaginationUnit.test.ets`](../entry/src/test/ThreadPaginationUnit.test.ets) | 分页管理器不变量的单元回归 |

## 2. 用户可观察行为

Thread 不是“每次只显示一页”的普通分页页面，而是从任意页建立窗口、随后向两侧连续扩展的帖子流。连续滚动模式必须满足：

1. 标题区固定在屏幕顶部，帖子列表在其后方滚动。
2. 普通进入或分页器跳页完成后，目标页首帖完整位于标题区下方。
3. 正文继续向上滚动时可以进入标题区；可读性由滚动联动的模糊与偏色保证。
4. 接近窗口末端时追加下一页，接近窗口开头时前插上一页；两种加载互不阻塞。
5. 前插不能改变用户正在阅读内容的屏幕位置。
6. 任意一次 `REPLACE` 后，旧请求、旧定位任务和旧前插事务均不能影响新窗口。
7. `ThreadNavMode.PAGE` 可选开启左右滑动（默认关闭）。开启后，当前页与前后相邻页各自持有列表和滚动控制器（**一页一 List**），滑动完成后直接切换交互归属。管理器窗口在滑页模式下始终只含当前 pane 页；已回收的页面按楼层 pid、视口偏移与短尾补白恢复（首次挂载无论是否活动页都恢复）。当前页完成定位后才在后台准备相邻页，且不得为已加载页或已有同页 pane 重复准备。运行中切换楼层导航模式或左右滑动开关（设置页修改后返回、页面被活动栈保留/隐藏）必须按 §4.4 的热切换规则把窗口收敛为新模式下的当前页单页结构。

## 3. 状态所有权

| 层 | 权威状态 | 不负责的内容 |
| --- | --- | --- |
| `ThreadPaginationManager` | `posts`、`pageOfIndex`、`loadedPageStart`、`loadedPageEnd`、`totalPages`、预取缓存、请求代际 | ArkUI 生命周期和滚动命令 |
| `ThreadPanel` | 加载模式、列表挂载状态、导航意图、可见索引、前插锚点和滚动视觉进度 | 重新定义分页事实 |
| `PostInfoDataSource` | `List` 所需的插入、删除、更新通知 | 保存第二套分页窗口 |
| `TitleScrollEffect` / `PanelNavBar` | 标题区几何与视觉映射 | 数据索引、页码和请求调度 |

`ThreadPaginationManager` 是帖子数组与页窗口的唯一事实来源。`PostInfoDataSource` 只能镜像管理器的提交结果，不得独立决定页面是否已加载。

## 4. 核心不变量

### 4.1 可见数据是连续页窗口

设当前窗口为闭区间 `[S, E]`：

- `1 <= S <= E <= totalPages`；首次有效提交后由服务端页码建立窗口。
- 只能把 `S - 1` 前插到窗口，或把 `E + 1` 追加到窗口。
- 更远页面可以先进入预取缓存，但不得越过相邻页直接进入 `posts`。
- `posts.length === pageOfIndex.length`，且 `pageOfIndex[i]` 是 `posts[i]` 的所属页。
- 跨页去重键是 `pid`，不是楼层号 `lou`。
- 相邻页为空，或其帖子全部因 pid 重复而被过滤时，窗口边界仍必须推进；否则边缘协调会无限请求同一页。
- `APPEND` 与 `PREPEND` 在同一请求代际内运行，并分别使用 `isLoadingMore`、`isLoadingPrevious`。
- 静默刷新（回复/贴条/编辑成功后）使用 `mergePage` 合并服务端一页：
  窗口内页按 pid 原地替换内容——内容变化时递增楼层渲染版本号 `uiRev`（LazyForEach
  键值 `pid + uiRev` 变化触发该楼层重建刷新），内容相同则保持 `uiRev` 不变（键值
  稳定、组件复用、无可见重建）；未见过的新 pid 仅当该页是"窗口末页且服务端
  总页数未增长"时追加到窗口末尾；`E + 1` 页整页追加并推进窗口。`mergePage`
  不调用 `reset()`，不推进请求代际，也不改变 `S`；提交前调用方必须校验代际。
- 编辑保护必须同时识别编辑前旧正文与提交的新正文（`EditContentGuard`）。三态判定抽为
  共享纯函数 `judgeEditGuardContent`，`mergePage` 与 REPLACE 整页替换的
  `applyReplaceEditGuard` 共用，规则只有一处：
  - 服务端正文 === 编辑前旧正文（read.php/CDN 缓存未失效）→ 旧缓存（STALE）：跳过该
    楼层覆盖，保留本地乐观正文，不推进 `uiRev`，也不把旧正文同步给引用弹窗；
  - 服务端正文 === 提交的新正文 → 正常确认（CONFIRMED）覆盖；
  - 服务端正文既非旧正文也非提交正文（服务端归一化新正文）→ 接受服务端正文覆盖
    （NORMALIZED），并按实际生效正文同步仍打开的引用弹窗。
  只传 `protectedContent`（pid → 新正文）的旧调用保留为兼容降级：无旧正文可判定时，
  内容与提交正文不一致一律按旧缓存跳过。编辑快照未确认期间，**所有**可能合并/替换到
  该楼层的路径（`refreshReplies`、`silentRefreshAfterPost`，包括回复/贴条触发的非
  EDIT 合并，`loadPosts(REPLACE)` 整页替换，以及树页 `mergeTreePage` 补页）都必须携带
  同一保护。`loadPosts(REPLACE)` 拿到 `result.posts` 后、`replaceWith` 与建 pane 之前用
  `applyReplaceEditGuard` 按编辑 pid 查找并处理（窗口外编辑跨页跳转）：
  - 命中旧缓存 → 克隆命中楼层并写入提交正文，替换 `result.posts` 对应项后建立新窗口/
    数据源，页面显示乐观正文；入参数组与对象均不被修改，不污染共享对象；快照保留，
    等待后续确认/归一化；
  - 命中确认/归一化 → 沿用服务端楼层对象，按实际生效正文 `syncPost` 给仍打开的引用
    弹窗并清理快照；
  - 页面不含编辑 pid → 原样进入新窗口，快照跨页保留等待目标页；不得因 REPLACE 开始时
    的 `invalidateRefresh` 无条件清空快照。
  清理时机只有：切帖（`onThreadChanged`）、离页（`aboutToDisappear`）/复用入场
  （`aboutToAppear`）、新编辑覆盖（`handleEditSend`）与确认/归一化收尾；
  `invalidateRefresh` 只作废刷新 token 与刷新态，不管理编辑快照。树页整帖重抓回退
  （目标页不匹配、合并被拒、目标缺失等）也要保留 pending edit 保护：服务端仍是旧正文
  时保留乐观正文，已返回新正文/归一化正文时接受并同步弹窗；主楼 `pid=0` 是合法编辑
  目标，不得被 `pid>0` 或 `target<=0` 判定排除。

### 4.1.1 主动刷新（顶部下拉 / 底部下拉 / 刷新按钮）

主动刷新统一走 `resolveRefreshPlan` 解析范围、`ThreadPaginationManager.mergePage` 提交，
不再使用「只同步总页数后丢弃响应」的路径：

| 触发 | 刷新目标页 | 是否允许追加后续新页 | 滚动行为 |
| --- | --- | --- | --- |
| 顶部下拉（列表位于真正起点，任何页码/模式均可触发） | `loadedPageStart`（传统单页即当前页） | 否 | 原地更新，保留当前滚动位置，不跳末尾 |
| 底部下拉（`scroller.isAtEnd()` 且 `loadedPageEnd === totalPages`） | `loadedPageEnd` | 仅无缝连续窗口模式 | 保持底部位置，新增页追加在窗口末尾 |
| 刷新按钮（当前可见页为末页） | `loadedPageEnd` | 仅无缝连续窗口模式 | 同上 |
| 刷新按钮（当前可见页非末页） | `displayPage` | 否 | 原地刷新当前可见页，同步 `totalPages` |

- 顶部下拉不得再要求 `displayPage === totalPages`：多页帖的首页/中间页只要在列表真正顶部
  就可以刷新窗口起始页；刷新结果原地合并，窗口不因发现新页而跳到末尾。
- 末页刷新在**无缝模式**（`threadNavMode !== PAGE`）下可继续请求 `E+1` 并按相邻页逐页合并，
  保留连续窗口追加；在**传统翻页 / 滑页模式**下只原地更新当前 pane 页并同步 `totalPages`，
  不得把新增后续页追加进当前活动 pane——后续新页由独立 pane 的 `warmSwipePages` / `preparePane`
  准备，防止管理器跨多页而 pane 单页造成重复/重叠或位置丢失。
- 非末页刷新按钮必须真正合并内容（`mergePage` 原地替换/同页追加）并更新数据源与页数；
  无法开始刷新（加载中、定位/前翻事务中、单帖视图、正在翻页或恢复等）时给出明确提示，
  不得请求后静默丢弃。
- 刷新请求使用独立的 `refreshToken`：`loadPosts(..., REPLACE)`、`onThreadChanged`、
  `aboutToDisappear` 递增 token 并立即清 `refreshingReplies` / `busyEdge`；旧请求提交前同时
  校验 token 与分页代际，其 `finally` 仅在 token 仍为当前值时清理刷新态。`handleListTouch`
  的 `busyEdge` 清理同样按 token 守卫，避免旧刷新清掉新会话的提示状态。
- 刷新/追加使帖子数量或窗口边界变化时统一调用 `clearResumeSpaceOnContentChange` 清除
  `resumeSpace` 与活动 pane 的短尾补白，避免自动恢复残留空白；滑页恢复时 `space` 随 pane
  的楼层锚点一起保存与恢复。
- `updatePageCount` 只增不减（取当前 `totalPages`、`loadedPageEnd` 与服务端值的最大值），
  保持 `1 <= S <= E <= totalPages` 不变量；与 `mergePage` 的稳定总页数口径一致。
- 主动刷新成功合并后与静默刷新同一口径对账投票快照：对本次实际更新的已有
  `VoteSnapshot` 写入服务端 `score/score_2` 与页面当前已投集合，对主楼已有
  `PollVoteSnapshot` 用可解析的 `post.vote` 更新票数并保留 `submitted`，随后递增
  `threadVoteVersion` / `pollVoteVersion`；没有快照的 pid 不创建。

例如窗口为 `[9, 10]` 时，第 8、11 页可以提交；第 7、12 页即使已经返回，也只能缓存。

### 4.2 列表帖子索引是零基索引

对所有帖子相关操作：

```text
listPostIndex === managerPostIndex
```

- 第 `0` 个帖子就是 `posts[0]`。
- 标题区和顶部安全距离不占用 `ListItem`。
- 普通进入或分页器跳页定位帖子索引 `0`。
- pid 定位直接使用 `findPostIndex(pid)` 的结果。
- `onScrollIndex` 的中心帖子索引直接用于查询 `pageOfIndex`。
- 前插锚点按 pid 在新数组中重新查找，不猜测前插数量。

列表末尾存在一个加载/完成状态项，但它不属于 `posts`，也不进入 `pageOfIndex`。不得为标题栏重新添加顶部伪 `ListItem`，也不得引入全局 `index + 1` 或 `index - 1` 补偿。

### 4.3 `REPLACE` 切换请求代际

活动页面内，只有 `loadPosts(..., REPLACE)` 会调用 `ThreadPaginationManager.reset()` 并切换请求代际；页面销毁时也会重置管理器，使未完成任务失效。代际计数只递增、不归零。每个请求和延迟任务捕获发起时的代际，提交前必须与当前代际一致。

由此得到：

- 新 `REPLACE` 使旧网络响应和旧下一帧任务失效。
- `APPEND`、`PREPEND` 和同一窗口的预取共享当前代际。
- 代际检查负责异步隔离；不得用固定延时假设请求或布局已经完成。

### 4.4 `REPLACE` 定位是挂载后事务

`isLoading` 分支会卸载旧 `List`。数据返回时，新 `List` 尚未存在，因此替换加载按以下顺序执行：

1. 取消旧列表定位和前插锚点，重置管理器并记录新代际。
2. 请求目标页；响应代际有效时调用 `replaceWith` 和 `PostInfoDataSource.replaceAll`。
3. 用 `prepareListNavigation` 保存目标页与可选 pid，不立即滚动。
4. 退出加载态，使 `List` 重新创建。
5. `List.onAppear` 将 `listMounted` 设为 `true`。
6. 下一帧执行页首定位、路由 pid 居中定位或阅读进度顶对齐定位。
7. 清除定位事务后，再恢复边缘协调。

在 `listMounted === false` 时调用 `scrollToIndex` 不能视为成功定位；命令可能无异常但不会作用于新列表。

默认检测到阅读进度时提示「前往查看」。开启「自动恢复阅读位置」后，普通入口先读本地进度，直接请求记录页，将记录楼层顶对齐到导航栏下方。短尾页按实际缺口补足末尾空间。明确指定页码或楼层的入口沿用路由目标。

传统翻页开启「左右滑动翻页」后由水平 PanGesture 裁定。拖动时平移已挂载的列表，松手位移达到阅读区宽度的 12%（限制在 30–58 vp）才翻页，完成和取消都使用临界阻尼。列表顶部（真正起点，不要求末页）和详情末页边界刷新要求单指在边界起手并向外拉动至少 80 vp，松手时再次判定。上滑隐藏底栏，下滑恢复。

滑页翻页手势绑定在活动 List 上时必须使用普通 `.gesture(...)`（默认子级优先），不得使用
`.priorityGesture(...)` 抢占正文代码块/宽表的内层横向 `Scroll`。`ReadingGesture` 的方向锁定与
`updateSlide` 的位移判断共用同一个横向比例函数 `isHorizontalSwipeDrag`（横移绝对值至少为纵移的 1.4 倍）：
横向锁定后按滑页处理、否则归入纵向，斜向滑动不会出现两个方向都不响应。

滑页恢复规则（一页一 List）：

- 新创建的 `ThreadPane` 若在 `pagePositions` 中已有历史锚点，标记 `pendingRestore`；首次挂载
  `onAppear` **无论是否活动页**都恢复锚点（活动页不得跳过），修复 1→2→3→2→1 回退丢位置；
- 离开页面时保存 `pid`、`offset` 与 `space`；恢复时按 `extraOffset = H - offset` 回到原位置，
  并把 `space` 带回 pane 的 `contentEndOffset`（活动页同步到 `resumeSpace`）；
- 恢复完成前（`pendingRestore` 为真）忽略恢复滚动命令发出前的默认 `onScrollIndex`（避免
  `start=0` 覆盖 `lastScroll*`/`displayPage`），也不记录阅读进度；恢复滚动命令发出后记录真实
  可见索引，恢复出锚点 index 后才更新 `lastScroll*` 并调度进度记录；
- `preparePane` / `warmSwipePages` 不得为管理器已加载页或已有同页 pane 再创建 pane；
- 底部刷新/静默合并不得把新增后续页追加进当前活动 pane，`onScrollIndex` 也不再通过改写
  `pane.page` 或重建驻留 pane 来「跟随」多页窗口。

滑页锚点恢复的健壮性约束：

- 恢复锚点的两个 `setTimeout`（0ms / 20ms）除 `pane.mounted` 与 `pendingRestore` 外，必须校验
  页面级恢复代际 `paneRestoreToken`；该代际在 `REPLACE`、切帖、离页与清 pane（`clearSwipePages`）
  时递增，避免离开或重建后旧定时器改写 `lastScroll*`、`displayPage` 或调度进度。
- 锚点 `pid` 不在新 pane（被删除 / 被过滤 / 服务端改版）时：若该 pane 是活动页，必须重置
  `lastScrollStart/Center/End`、`displayPage = pane.page` 与 `resumeSpace`（pane 的 `space` 归零），
  再恢复边缘协调与进度记录，不得沿用旧页索引。

运行中热切换（设置页修改 `threadNavMode` / `swipePageEnabled`，页面被活动栈保留/隐藏时同样生效）：

- `ReadingSettings.setThreadNavMode` / `setSwipePageEnabled` 在生效值改变时递增 AppStorage
  `threadPagingVersion`；`SettingsStore` 的加载与 `reset`（清空本地数据）统一发布时也递增，
  覆盖绕过 setter 的路径。
- `ThreadPanel` 以 `@StorageProp('threadPagingVersion') @Watch` 监听，只在「上次生效的
  navMode / canSwipe」真正变化时归一化；`canSwipe = swipePageEnabled && threadNavMode === PAGE`，
  因此 SEAMLESS 下切换 `swipePageEnabled` 不触发重建。初始挂载/同步阶段只记录基线，不触发。
- 归一化：作废在途刷新与进度调度，清空 `panes` / `pageRequests` / `pagePositions`（与
  `clearSwipePages` 同时递增 `paneRestoreToken`、`resumeTicket`），再按当前 `displayPage`
  （钳制到 `1..totalPages`）调用 `loadPosts(REPLACE)` 重建单页窗口；加载中（挂起的 REPLACE
  本身会构建单页窗口）与错误态不重复发请求。
- 由此 SEAMLESS→PAGE+swipe 后管理器窗口只剩当前页，`preparePane` 不会因 `isPageLoaded`
  拒绝相邻页；PAGE→SEAMLESS 后邻页 pane 已被清除，不会与连续窗口重叠。隐藏页面在后台完成
  重建，返回时处于一致的当前页。

### 4.5 `PREPEND` 是显式锚点事务

`maintainVisibleContentPosition(true)` 已启用，但当前实现仍以显式 pid 锚点恢复作为前插事务，不能只依赖框架的自动保持。

事务步骤：

1. 提交上一页前，以 `lastScrollStart` 对应帖子为锚点，记录其 `pid` 和 `getItemRect(index).y`。
2. 设置 `prependAnchorPending`；事务期间忽略中间态 `onScrollIndex`，并暂停 `reconcile`。
3. 管理器提交相邻上一页，数据源前插实际新增帖子。
4. 下一帧按 pid 查找锚点的新索引。
5. 使用以下偏移恢复原屏幕位置：

   ```text
   H = statusBarHeight + NAV_BAR_H
   restoreOffset = H - anchorOffset
   scrollToIndex(anchorIndex, START, extraOffset = restoreOffset)
   ```

6. 再下一帧更新可见索引与显示页，结束事务并重新协调边缘加载。

锚点 pid 丢失、未插入新帖子或新 `REPLACE` 开始时必须取消事务。

### 4.6 生命周期收尾与异步守卫

- 离页（`aboutToDisappear`）与切帖（`onThreadChanged`）必须**先** `recordReadingProgress()`，
  **再** `clearSwipePages()`：`clearSwipePages` 会让 `isActivePaneRestoring()` 立即变假，
  先清再记会把锚点恢复 20ms 窗口内的旧/默认索引写成真实进度；同时 `clearSwipePages` 递增
  `paneRestoreToken` / `resumeTicket`，旧定时器与旧滚动回顶事务随之作废。
- `restorePaneAnchor` 的 0ms / 20ms 定时器除 `pane.mounted` / `pendingRestore` 外必须校验
  `paneRestoreToken`；仅靠 `pane.mounted` 无法阻止离页/切帖/重建后旧定时器改写状态。
- 投票记录异步加载（`loadPersistedVotes`）在 `await` 前捕获 `voteLoadToken`、`tid` 与 `uid`；
  `onThreadChanged` / `aboutToDisappear` 递增 token；`await` 后任一不匹配或已登出即丢弃，
  避免快速切帖时旧帖 `votedUpPids` / `votedDownPids` 覆盖新帖并算错 VoteSync 的 delta。

## 5. 导航和加载流程

### 5.1 普通进入与分页器跳页

- 普通进入使用路由提供的 `threadPage` 建立单页窗口。
- 分页器跳到其他页使用 `REPLACE`。点击当前页码直接平滑滚到该页第一楼，不重载。
- 总页数至少为三页时，首页显示「1 | 2 | … | 到」。省略号与「到」共用选页弹窗。
- 用户主动跳页、只看楼主切换、回复后刷新和编辑后刷新不得继承旧的目标 pid。
- 请求失败后的重试保留本次路由定位意图。
- 回复/贴条/编辑成功后默认走静默刷新（`silentRefreshAfterPost` → `mergePage`）：
  不重建窗口、不发生位移，且不得设置 `pendingTargetPid`。窗口停在中间页时
  新楼层不在窗口内、数据无变化，不发起请求；贴条/编辑刷新目标楼层所在页，
  合并该页后即结束，不逐页推进窗口。回复场景仅在无缝模式且窗口覆盖末页时
  逐页合并服务端新增的后续页；滑页/传统翻页模式只原地更新当前 pane 页并同步
  `totalPages`，新增后续页交给独立 pane 的 warm/prepare，不追加进当前活动 pane。
- 编辑成功后先记录编辑快照（pid、编辑前旧正文、提交的新正文；旧正文须在改写目标
  楼层之前读取），再以提交正文乐观更新本地楼层（换行转 `<br/>`，其余 BBCode 原样），
  并递增该楼层 `uiRev` 使 LazyForEach 键值变化立即重建显示；再发起静默刷新：
  刚提交后 read.php/CDN 缓存可能未失效，乐观更新保证用户第一时间看到新正文。
  静默刷新按三态处理：返回编辑前旧正文（缓存未失效）时跳过覆盖、保留乐观正文；
  返回提交正文时确认；返回既非旧也非新的正文（服务端归一化）时接受服务端正文。
  旧缓存被保护期间不向引用弹窗同步旧正文；归一化被接受或确认后按实际生效正文
  `syncPost` 给仍打开的弹窗，并清理编辑快照。编辑目标不在当前 `mgr` 窗口时（引用弹窗
  编辑窗口外楼层），静默刷新因目标不在窗口不发起请求，编辑快照保留；用户之后跳到该
  楼层所在页（分页器跳页、「前往查看」、单帖兜底等最终都走 `loadPosts(REPLACE)`）时，
  整页替换在 `replaceWith`/建 pane 之前用 `applyReplaceEditGuard` 按同一三态纯逻辑处理：
  命中旧缓存时克隆替换为乐观正文（页面与数据源显示新正文，不改写服务端对象）；命中
  确认/归一化时接受服务端实际生效正文并 `syncPost` 弹窗、清理快照；该页不含编辑 pid
  时原样进入新窗口并保留快照继续等待目标页。快照只在切帖 / 离页 / 复用入场 / 新编辑
  覆盖 / 确认后清理，REPLACE 开始时的 `invalidateRefresh` 不再清空快照。树页局部合并由
  `TreeSubmitContext.oldContent` / 面板 pending edit 保护承载同一语义；目标页缺失、
  合并被拒或合并异常回退 `loadTree(true)` 整帖重抓时保护继续生效（含主楼 `pid=0`）。
- Toast 的「前往查看」是用户显式的新定位意图：目标 pid 解析链为 post.php 响应
  pid → 静默刷新追加的新楼层 pid（仅回复场景记录；并发回复时窗口末尾可能为他人
  楼层，属近似；每次新回复开始前先清空旧记录，避免跨回复残留）→ 仍未知时加载服务端末页并定位其最后一个楼层（`pendingTargetLastPost`，
  由 REPLACE 提交分支消费为末项 pid）。窗口内命中直接居中滚动（零请求）；未命中
  时以新 pid 发起整页 `REPLACE` 定位（请求不携带 pid），页内未命中再走一次单帖
  兜底；只看楼主模式下提前提示不可见。

### 5.1.1 只看楼主的数据源参数（与官方新版对齐）

「只看楼主」切换是 `REPLACE` 加载第 1 页，请求参数跟随官方新版文章页
（`ArticleDetailViewModel.onAuthor` → `ArticleRepository.getArticle`，后端同为
`read.php __output=17`）：

| 主题类型 | `authorid` | `opt` | 说明 |
| --- | --- | --- | --- |
| 普通帖 | 楼主 uid | 空 | 服务端按 uid 过滤 |
| 匿名帖 | `-1` | `512` | 官方 `CurrentTopic.isAnonymity()` 即 `tAuthorId == "-1"`；匿名楼 uid 是页内局部号（逐页重排），不能拿它做过滤参数 |
| 关闭只看楼主 | 空 | 空 | 回到全帖 |

官方**不做客户端二次过滤**。本工程在此基础上保留一层 `authorKey` 兜底：服务端忽略过滤参数时
仍按楼主身份筛一遍，服务端过滤生效时该兜底不改变结果。楼主身份未知（uid 与稳定 `authorKey`
都没有）时不允许开启——与官方 `onAuthor()` 在 `currentTopic == null` 时直接返回一致。

### 5.2 边缘加载与预取

`onScrollIndex` 更新 `lastScrollStart`、`lastScrollEnd` 和中心页码，然后调用 `reconcile`：

- 末端进入 `PAGE_LOAD_AHEAD_ITEMS` 范围时提交缓存或请求 `E + 1`。
- 开头进入同一阈值范围时提交缓存或请求 `S - 1`。
- `listNavigationPending` 或 `prependAnchorPending` 为真时暂停协调。
- 空页或全重复页不会引起列表索引变化，提交后必须显式安排下一次 `reconcile`。
- 预取可以并行、乱序完成，但结果只写入按页缓存；可见窗口仍逐页提交。

### 5.3 pid 与引用跳转

当前解析协议把引用头 `[pid=目标pid,主题tid,目标页]Reply[/pid]` 的第三段作为路由页码透传。Thread 不根据楼层号重新推导页码。

定位规则：

1. 正文内的同帖引用默认按原逻辑跳转。开启「弹窗查看引用楼层」后，在居中弹窗中显示引用内容，优先复用已加载楼层。弹窗可以继续打开引用，系统返回和点击外部各关闭一层。引用弹窗控制器必须在页面 `@Component` 的方法内构造（`CustomDialogController` 只有在组件上下文中才生效，不能搬进普通导出函数，否则 `open()` 不会弹出弹窗；页面只共享 `QuoteDialogStack` 门面的层登记/关闭/同步与弹窗内容组件），并统一登记在全局活动层注册表，`floatingLayerStore.quoteDialogDepth` 只是活动层数的镜像：首层使用页面遮罩 `scrim`，嵌套层以及叠在其上的回复 / 编辑半模态、AI 任务选择、资料卡让位为 `nestedScrim`。只有真正离开/切换上下文（活动栈变化、切帖、页面销毁、从资料卡进入资料页/主题列表/AI 页、以及 AI 任务入口 `launchAiTask` 发起 `pushUrl` 前）才由 `closeAllActiveQuoteDialogs()` 统一关闭整个引用弹窗栈（`MainPage.onPageHide` 同时覆盖应用切后台/锁屏，不得在这里关闭引用弹窗，否则切后台回来弹窗已被误关）；退出登录/清空浮层（`FloatingLayerStore.clear`）经注册的清理回调先调用 `closeAllActiveQuoteDialogs()` 再清浮层栈，保证活动层注册表与 `quoteDialogDepth` 一致；仅打开资料卡、图片查看器或回复/编辑不关闭，弹窗内 `@` 用户 / 资料卡链接与头像同属非离页路径、保留引用栈。弹窗销毁时 `aboutToDisappear` 幂等移除本层作为自愈。弹窗内编辑成功后把更新后的楼层同步给仍打开的弹窗：静默刷新/补页确认或接受服务端归一化正文后按实际正文再校正一次，旧缓存被保护时不把旧正文同步给弹窗；窗口外编辑跳到目标页的 REPLACE 整页替换同样按三态校正（旧缓存克隆保留乐观正文，确认/归一化回写服务端正文）。弹窗内用 `pid + uiRev` 键的 `ForEach` 重建正文子树（`BBCodeContentView` 的分组缓存只在重建时刷新）。弹窗内点赞/踩与投票帖提交均可正常操作：投票成功后页面把点赞状态/分数写入共享投票快照并递增 AppStorage `threadVoteVersion`，页面列表与所有已打开的引用弹窗内 `PostVoteBar` 按 pid 同步；投票帖提交后写入投票快照并递增 `pollVoteVersion`，页面与弹窗内 `PostPoll` 同步票数和已投状态，同时通过 `QuoteDialogPostSync.updateVote` 回写弹窗楼层模型分数。主动刷新/静默合并成功后会以服务端最新 `score/score_2` 与页面当前已投集合对账已存在的投票快照并递增版本号；主楼投票快照存在且 `post.vote` 可解析时用新票数更新并保留 `submitted`，避免刷新后的服务端分数/票数被旧快照盖住；没有快照的 pid 不强制创建。整帖重建（列表页 `REPLACE`、树页 `loadTree`）会先清空会话快照并从服务端重建楼层模型，因此不依赖快照对账；投票帖「未登录」错误只提示，不标记已投、不发布快照（避免把登录失效广播成已投）；登出/清数据（`VoteStore.reset`）与打开/切换帖子时清空会话快照，避免沿用旧会话的乐观状态。回复/编辑保留。系统材质弹窗内的楼层卡片使用自适应前景/中性底色，不复用页面实底配色。离线存档来源下引用头的线上页码按 `archiveStartPage` 换算为存档页序（主楼仅在存档从线上第 1 页起保存时可命中），越界给出明确的未包含提示。
2. 从外部路由进入时，先按路由页码请求整页，再在页内按 pid 定位。
3. 普通整页 `REPLACE` 不携带 pid。当前 NGA 接口在携带 pid 时返回单帖视图，其 `__PAGE`、`__ROWS` 和总页数语义不同，不能用于建立普通连续页窗口。带 pid 的单帖响应若解析出 0 个楼层，语义是目标楼层不存在 / 不可见（`THREAD_FLOOR_MISSING_ERROR`），不是解析失败。
4. 整页没有目标 pid 时只允许进行一次带 pid 的单帖兜底；`singlePostFallback` 防止循环兜底。
5. 进入单帖兜底前保存 `fallbackPrevTotalPages` 和目标页；单帖响应提交后恢复总页数和显示页，避免分页器消失或 `hasNextPage()` 永久为假。
6. 兜底仍未找到 pid 时提示目标楼层不存在，并回退到当前结果的索引 `0`。
7. 单帖兜底请求本身命中「0 楼层」（楼层已删 / 不可见）时不停在错误页：回退为重新请求第 1 页整页视图，回退前清空 `pendingTargetPid`（否则页内定位会再次触发单帖兜底形成循环），整页提交成功后提示「该楼层不存在或已删除」。整页回退也失败时展示整页的真实错误，不误报为楼层删除。回退结果以本次加载的局部返回值携带（`ThreadPageFetch.floorMissing`），不落组件字段，避免切页 / 切帖与在途请求交错产生误提示。

`pendingTargetPid` 只表示尚未完成的路由定位意图。定位成功、用户主动发起其他 `REPLACE` 或页面销毁后必须清除。

## 6. 标题区布局与 API 26 视觉契约

### 6.1 几何关系

`ThreadPanel` 使用覆盖式 `Stack`：`List` 占满视口，`PanelNavBar` 固定在 `(0, 0)`。标题区总高定义为：

```text
H = statusBarHeight + NAV_BAR_H
NAV_BAR_H = 44vp
contentStartOffset = H
```

`contentStartOffset` 只定义列表位于起点时的安全距离，不创建列表项，也不阻止后续正文进入标题区。

### 6.2 滚动重叠进度

`Scroller.currentOffset().yOffset` 的零点不是列表的视觉起点。设置 `contentStartOffset = H` 后：

```text
列表位于起点： yOffset = -H
首项到达屏幕顶部： yOffset = 0
```

标题视觉必须使用正文已经侵入初始安全区的距离：

```text
overlapDistance = max(yOffset + H, 0)
progress = clamp(overlapDistance / TITLE_SCROLL_EFFECT_DISTANCE, 0, 1)
TITLE_SCROLL_EFFECT_DISTANCE = 20vp
```

`20vp` 是本项目的视觉参数，不是布局偏移，也不应被描述为平台强制值。顶部回弹使 `yOffset < -H` 时，进度仍为 `0`。不得改回 `clamp(yOffset / distance)`；该写法会把效果推迟到首项到达屏幕顶部。

`onDidScroll` 的参数是本帧滚动量，不能直接累计为绝对状态。当前实现每帧读取 `Scroller.currentOffset()`，并在 `List.onAppear` 后重新校准。

### 6.3 渲染分工

滚动进度和空间渐变是两个不同维度：

- `progress` 线性控制当前最大模糊半径和标题偏色层透明度。
- `List.linearGradientBlur` 控制模糊在视口纵向的分布：标题区内为最大强度，标题底部以下 `32vp` 衰减到零。
- 最大模糊半径为 `16`；常量分别由 `TITLE_BLUR_RADIUS` 和 `TITLE_BLUR_FADE_DISTANCE` 定义。
- `PanelNavBar` 的偏色层覆盖 `H + 32vp`，标题区内使用 `title_backdrop_tint`，随后渐变到 `title_backdrop_clear`。
- 偏色层使用 `HitTestMode.None`，不得拦截帖子或标题按钮交互。

沉浸光感是 API 26 构建的固定视觉契约，不提供运行时开关或旧版实色回退：

- 返回、更多等标题操作按钮的背板是 36×36 的 `HdsMaterialHost`（HDS 材质宿主，材质块尺寸常量
  `TITLE_POD_SIZE`）：`PanelNavBar` 是自绘标题栏，不在 `Navigation` 标题栏内，ArkUI 的
  `systemMaterial` 在 Release 下拿不到材质，HDS 悬浮页签栏材质是这里唯一的通道
  （`docs/IMMERSIVE_LIGHT_DESIGN.md` §12.9）。材质块的形状由 HDS 规范决定，**不再是自绘的正圆**；
  真机待核对项见该节"标题栏按钮"。
- 右侧存在两个操作按钮时，按钮之间固定保留 `8vp` 间距（`TITLE_ACTION_BUTTON_GAP`）。
- 材质不做设备降级：设备不支持材质时按钮背板就是透明的，这是接受的结果。
- 标题操作必须使用语义明确的独立 SVG 资源，不在标题栏中混用文字操作；视觉图标与无障碍名称分别由 `rightIcon` 和 `rightIconAccessibilityText` 提供。
- 标题栏本体不使用整块材质；正文模糊由 `List` 承担，标题可读性由颜色渐变层承担。
- 不绘制用于强调标题底边的常驻分割线，避免形成独立矩形区域。
- 浮层不再自绘玻璃：更多菜单走 `bindMenu`（`menuMaterial`），页码选择器走 `bindPopup`
  （`popupMaterial`），菜单 / 气泡内部的输入框走 `dialogFieldMaterial`；右下角**常驻**的分页条与
  回复按钮走 `HdsMaterialHost`（HDS 材质宿主）。
  组件不得保存材质启用状态，也不得按持久化设置切换 `systemMaterial`。

### 6.5 正文图的长按识图（AI 图像分析）

正文图（含引用块内的图）已开启系统 AI 图像分析，**长按图片的文字区**即可识别文字并框选 / 复制。
同一能力也开在 `ImageViewer` 的三张轮播图上。分析类型**只保留文字识别**：不请求主体分割
（长按抠图）与对象查找——长按非文字区没有任何识别 UI，也就不会并存出第二套选取态。

- 开关只有一处：`.enableAnalyzer(true)`（API 11+，ArkUI `Image` 自带，**无需额外权限与依赖**——
  `ohos.permission.INTERNET` 已在 `module.json5` 声明）。默认值为 `false`，不写即关闭。
  正文图这一处的值绑 `@State analyzerEnabled`（取消选取态要把它关一次，见 §6.5.1）。
- **分析类型只能经构造下发**：`Image` 没有 `analyzerConfig` 一类的属性（那是 `Video` 的，
  `video.d.ts:965`），类型只能走构造第二个参数 `ImageAIOptions`（`image.d.ts:559`）。本工程统一用
  `common/media/ImageAnalyzerOptions.ets` 的 `createTextOnlyAnalyzerOptions()` 构造（只有
  `ImageAnalyzerType.TEXT`）。**不要退回不传 `types` 的写法**：不传时系统默认同时开启主体识别与
  文字识别（`image_common.d.ts:20-28` 原文），长按无文字的照片也会弹选区与系统菜单。
- 节点归属：正文图由 `BBCodeContentView.RenderImageContent` 渲染（`PostItem` 内部），
  **不在 `ThreadPanel.ets` 里**；改这一处同时覆盖引用块与就地播放的动态照片封面。
- `.draggable(false)` **必须保留**：它不决定识别是否生效（分析器的长按由系统内部处理，
  不属于拖拽类事件），但它是"长按只归识别"的消歧手段——`draggable(true)` 会让绑定到组件上的
  长按手势被拖拽消费（`image.d.ts` 原文）。真机长按无反应时先核对这一行是否还在。
- **主题列表预览图（`TopicListPanel`）显式保持关闭**（`.enableAnalyzer(false)`）：
  列表缩略图不是"大图预览场景"，且列表长按与卡片点击、滚动同处一条手势通道。
  **该差异是产品决策，不是平台限制**，不要"顺手统一"。
- 不做设备能力探测与降级：非国内设备、老设备与**模拟器**上该能力静默失效（长按无反应、不报错、
  不影响点击与缩放）。**模拟器不支持本特性，因此本条不能在模拟器验收。**
- 系统限制（**不是缺陷，不要当 bug 修**）：svg / gif 不参与分析；图需 ≥100×100；
  **长截图（高 > 宽×7）不做文字识别**；支持语种为简繁中文、英文、维吾尔文、藏文。
- **只做文字识别的代价（已知、可接受）**：长按**没有文字的照片**不会有任何识别 UI，但选区取消
  链路仍会把这次长按记成一次会话，于是紧接着的那一次单击会被吞一次（表现为"点了没反应"，再点
  即正常）。系统没有"这次分析是否真的出了选区"的回执可用，判据只能是长按本身。

#### 6.5.1 选取态的取消（会话登记 + 集中拆除）

系统只在长按之后**接管**识别交互，**没有**"清除选区"接口：`startImageAnalyzer` /
`stopImageAnalyzer` 只存在于 `XComponentController` 与 `CanvasRenderingContext2D`，Vision Kit 的
`VisionImageAnalyzerController` 只有 `setImageAnalyzerVisibility`（官方文档写的是"设置 AI 识图
**控件**的可见性"，示例里用于在 `aboutToAppear` 隐藏 AIButton；**它是否连已显示的选区一并收起
本地无证据**）与只读的界面状态查询（`getImageAnalyzerUIStatus`）。因此**在不引入 `@kit.VisionKit`
的前提下**，`Image` 上唯一可用的杠杆是**把 `enableAnalyzer` 关掉一次**：组件不再支持 AI 分析 ⇒
分析器整体拆除 ⇒ 选取态与系统文本菜单一并消失，稍后再打开即恢复长按识图。

取消契约（三条取消路径 + 一条"不取消"）：

| 交互 | 行为 |
| --- | --- |
| 单击**产生选取态的那张**正文图 | **只取消选取态**，这次点击不进查看器；再点一次才进 |
| 单击正文里的其它图片（含**别的楼层**的图） | 先收掉选区，再照常进查看器（点的是另一张图，拦下来反而莫名其妙） |
| 单击正文任意位置（含正文文字、链接、折叠块、动态照片角标…） | 取消选取态，各元素原有点击行为不变 |
| 滑动宿主列表（帖子列表 / 私信详情 / 个人主页）与正文内的横向滚动（代码块 / 宽表） | 取消选取态。系统在滚动过程中只是把文本菜单临时收起、松手又放出来，**必须主动拆** |

实现要点（**改这块之前先读**）：

- 会话登记表在 `common/media/ImageAnalyzerSession.ets`。登记必须**跨组件**：触发取消的交互
  常常发生在别的楼层（滚动起点甚至不在那一层）。正文组件在 `aboutToDisappear` 必须注销会话，
  否则列表回收楼层后登记表会持有已销毁组件的回调。
- 长按判定**不用 `LongPressGesture`**：绑到组件上的长按手势会与分析器内部的长按**竞争**
  （`draggable(false)` 之后这类手势是生效的），赢了就等于掐掉系统识图。改用 `onTouch` 计时：
  `ANALYZER_LONG_PRESS_MS = 400` 是对 **ArkUI 长按手势默认阈值 500ms**（分析器内部阈值官方
  **未公开**，只能按手势默认值推断）留的提前量，判定结果只用于"取消 / 进查看器"分流，不消费任何
  事件；位移超过 `ANALYZER_LONG_PRESS_SLOP = 10vp` 即撤销判定。若按下被分析器接管而只收到
  `Cancel`，由 `ANALYZER_CANCEL_FALLBACK_MS = 250` 补判（**只补判 `Cancel` 不补判 `Up`**：
  `Cancel` 不是点击，补判错了最多吞掉下一次单击；对 `Up` 补判会把三百毫秒的慢点击直接吞掉）。
- **取消不能只挂在图片的 `onClick` 上**：系统选区浮层盖在图上，点击可能被浮层消费掉，那时
  `onClick` 不触发、选区就再也收不掉。因此图片自己的 `Up` 也承担取消，并置
  `suppressImageTap` 把紧随其后的那次 `onClick` 按下去——保住"第一次点击只取消、不进查看器"。
  该标记在下一次按下即复位，不会外泄。
- 正文根容器用 `onTouch` 而不是 `onClick` 收"点击正文"：点击本身是手势，父子同类手势只会有一个
  响应（正文内每个可点元素都自带 onClick），而触摸事件自叶向根冒泡，根容器一处即可覆盖全部
  可点元素。图片自己的 `onTouch` 先于根容器执行，据此把"落在图上的点击"让位给图片自己处理。
- 拆除后必须**跨帧**再重新武装（`ANALYZER_REARM_DELAY_MS = 150`）：同一帧里的 `false → true`
  会被状态批处理合并成空操作，分析器根本不会被拆掉。代价是该正文组件整树重渲染两次——只有
  真有会话时才会走到这里（登记表空表早退），滚动等无会话路径不付这个成本。
- 已知副作用（可接受）：**程序化滚动**（跳页定位、锚点补偿、翻页前插引起的偏移变化）同样会落在
  `onDidScroll` 上，因此也会收掉选区；长按了**无识别内容**的图（gif / svg / <100×100 / 长截图，
  见 §6.5）同样会成立会话，于是"下一次单击该图"会被吞一次。两者都能重新长按找回。
- 覆盖范围是**正文组件内部**：楼层其它区域（头像、动作栏）与 `ImageViewer` 内的手势**不在**
  本契约内，这是产品选择，不要顺手扩大（要扩就先确认交互，再把取消调用接到对应容器上）。
  另外两点边界：**按图片地址**判定会话归属，同一地址在一层里出现两次视为同一张图；路由入栈时
  底层页面不销毁，因此"导航离开"不会取消选区（未被要求，真机若发现浮层残留再在路由处补一行）。

完整 API 契约、约束出处与真机验收清单见
[`docs/research/IMAGE_TEXT_RECOGNITION_GUIDE.md`](research/IMAGE_TEXT_RECOGNITION_GUIDE.md)。

### 6.4 共享实现的适用条件

`TitleScrollEffect` 和 `PanelNavBar` 是共享实现，不是 Thread 专用视觉副本。页面直接复用时必须同时满足：

1. 正文由可取得绝对偏移的 ArkUI `List` 或 `Scroll` 承载。
2. 标题栏固定覆盖在正文视口顶部，正文容器占满标题栏后方的可用视口。
3. 初始避让使用同一个 `contentStartOffset = H`，不得通过标题占位行或伪数据项实现。
4. 模糊只作用于正文容器，标题偏色只由 `PanelNavBar.scrollEffectProgress` 控制。

当前 `SettingsPanel`、`ProfilePanel`、`FontSizeSettingsPanel`、`TtsSettingsPanel`、`AiSettingsPanel`、`AiChatPage` 和 `MessageDetailPanel` 已按上述条件调整布局并复用相同模型。`MessageDetailPanel` 自己持有标题栏和列表滚动状态；路由容器不得替它代持标题栏，否则无法建立可靠的滚动联动。

`WebViewPanel` 不满足第 1、3 项：`Web` 可报告网页滚动位置，但没有与 ArkUI `contentStartOffset` 等价且不修改网页文档的能力。因此该页面保留非重叠的静态标题布局，并由页面根节点绘制不透明 `AppColors.bg`，避免网页加载或透明区域暴露活动栈下层内容。不得为了表面一致向任意网页注入顶部 DOM/CSS，也不得未经约束切换为 `FIT_CONTENT` 后放入外层 `Scroll`；这两种做法分别会改变网页布局语义，或引入页面高度与无限加载限制。

## 7. 已知故障模式

| 现象 | 根因 | 正确处理 | 禁止的补丁 |
| --- | --- | --- | --- |
| 首帖被标题遮挡，pid 与页码索引错位 | 顶部伪 `ListItem` 把布局占位混入数据索引 | 使用 `contentStartOffset`，帖子索引保持零基 | 全局 `index +/- 1` |
| 跳页后没有回到页首或目标 pid | `List` 尚未重新挂载时执行滚动 | 保存定位意图，等待 `onAppear` 后下一帧执行 | 增加固定延时或重复滚动 |
| 前插后内容跳动或连续回载多页 | 数据前插期间使用瞬时旧索引继续协调 | pid 锚点事务期间暂停回调和 `reconcile` | 按新增条数猜测新索引 |
| 前插恢复方向相反 | `extraOffset` 符号未同时考虑标题安全区和原 y 坐标 | 使用 `H - anchorOffset` 并在设备上核对 | 叠加经验常量 |
| 标题模糊到首项抵达屏幕顶部才开始 | 把 `currentOffset` 的负起点裁为零 | 使用 `yOffset + contentStartOffset` | 用更激进的透明度曲线掩盖时机错误 |
| 引用跳转后只剩一帖且分页器消失 | 普通整页请求携带 pid，或单帖响应覆盖真实总页数 | 整页请求不带 pid；兜底前保存并恢复总页数 | 把单帖响应当作普通页窗口 |
| 回复成功后旧窗口被静默刷新污染 | 静默刷新响应未校验请求代际 | 提交前比较发起时代际，不一致即丢弃 | 依赖请求返回顺序 |
| 快速跳页后旧页面覆盖新页面 | 旧响应未做请求代际校验 | `REPLACE` 推进代际，提交前比较代际 | 依赖请求返回顺序 |
| 长按识图后选区永不消失：点图直接进查看器、滚动后文本菜单又回来、点正文文字只把菜单临时藏起来 | `Image` 的 AI 分析没有"清除选取"接口，选区随组件存活；系统只在滚动中临时收起菜单 | 会话登记 + 关一次 `enableAnalyzer` 把分析器整体拆掉（§6.5.1） | 组件内自查（覆盖不到别的楼层与列表滚动）、用 `LongPressGesture` 抢长按（会把系统识图一起掐掉） |
| 编辑成功后楼层正文不刷新 | LazyForEach 键值只含 pid，内容变化不改变键值，`onDataChange` 不触发组件更新 | 内容变化时递增 `uiRev`（键值 `pid + uiRev`）重建该楼层；静默刷新按编辑保护三态处理：旧缓存跳过、提交正文确认、归一化正文接受 | 只改 `content` 后 `updateAt`（键值不变不刷新）；整体 `replaceAll` 重建（破坏窗口与滚动） |
| 编辑提交后正文变回旧内容，或服务端归一化正文永远不生效 | 旧实现只拿新正文做保护，任何 `content !== newContent` 都当旧缓存跳过，归一化分支恒不成立；树页 `mergeTreePage` 还把 guard 命中但不同的正文强制改回 guardContent；跨路径/整帖重抓未携带保护，`pid=0` 主楼被 `guardPid>0`/`target<=0` 排除 | `EditContentGuard`/`mergeTreePage` 同时识别旧正文（旧缓存）与服务端归一化正文，三态判定抽为共享纯函数 `judgeEditGuardContent`；编辑快照未确认时 `refreshReplies`、`silentRefreshAfterPost`（含非 EDIT 合并）、`loadPosts(REPLACE)` 的 `applyReplaceEditGuard`、树页补页与 `loadTree(true)` 回退都携带同一保护；归一化/确认后按实际正文 `syncPost` 并清理快照，旧缓存被保护时不误同步旧正文；主楼 `pid=0` 正常参与保护与目标判定 | 继续只凭新正文判等并跳过所有不一致正文；只在 EDIT 分支构造保护；用 `pid>0` 判断编辑目标是否存在；在每次 REPLACE 开始时清空快照 |
| 引用弹窗编辑窗口外楼层后跳页显示旧缓存正文，或服务端归一化正文回写不了弹窗 | 窗口外编辑时 `silentRefreshAfterPost` 因 `targetIndex<0` 返回；后续 `loadPosts(REPLACE)` 整页替换不经 `mergePage`，旧实现又在每次 REPLACE 的 `invalidateRefresh` 清空 `lastEditSnapshot`，目标页既无旧缓存保护也不会回写弹窗 | `loadPosts(REPLACE)` 在 `replaceWith`/建 pane 前调用 `applyReplaceEditGuard`（与 `mergePage` 共用 `judgeEditGuardContent` 三态判定）：命中旧缓存时克隆替换 `result.posts` 命中项并写入提交正文（不改写服务端对象），页面与数据源显示乐观正文、保留快照；命中确认/归一化时按实际生效楼层 `syncPost` 弹窗并清快照；不含编辑 pid 的 REPLACE 原样提交并保留快照跨页等待。快照只在切帖/离页/复用入场/新编辑覆盖/确认或归一化后清理，`invalidateRefresh` 不再清 | 在每次 REPLACE 开始时清快照；直接原地改写服务端 `result.posts` 污染共享对象；只在 REPLACE 命中后清理而忽略旧缓存需继续等待确认。剩余风险：滑页直接切到已预取 pane（`swipePage` 的 `replaceWith`）与 `APPEND`/`PREPEND` 首次加载目标页等不经过 `loadPosts(REPLACE)` 的路径仍未接入该保护；离线存档编辑因 `silentRefreshAfterPost` 短路没有静默确认，REPLACE 读到的存档旧正文按旧缓存保留乐观正文、快照保留至切帖/离页/新编辑；连续两次编辑且前一次未确认时 `oldContent` 取自弹窗中的乐观正文，旧缓存可能被三态判为归一化 |
| 点赞/踩成功后数字与颜色不刷新或整层闪烁 | `PostInfo` 非 `@Observed`，分数内部字段变更不能驱动 LazyForEach；父层投票状态更新还可能用旧 `@Prop post.score` 覆盖动作栏 | `PostVoteBar` 在点击事件内先写入局部 `@State`，失败回滚，成功按本次操作语义确认最终状态；移除点赞状态的旧值 `@Watch` 同步；请求期间屏蔽同楼层重复提交 | 点赞路径递增 `uiRev` 或重建包含图片/正文的 `PostItem` |
| 引用弹窗在资料卡 → 资料页/AI 页后仍残留，上层浮层继续用 `nestedScrim` | `CustomDialog` 不随 `Stack` 页面切换自动关闭；各页面私有栈与 `quoteDialogDepth` 双源 | 全局活动层注册表 + `closeAllActiveQuoteDialogs()` 在活动栈变化、切帖、页面销毁、资料卡离页导航与 AI `pushUrl` 入口前统一关闭；`MainPage.onPageHide` 含切后台/锁屏语义不关闭引用弹窗；`FloatingLayerStore.clear` 经注册清理回调先关弹窗再清栈；弹窗 `aboutToDisappear` 幂等自愈；深度由注册表重算 | 只在单个 `aboutToDisappear` 关闭；在各调用点手工增减深度；在 `onPageHide` 关弹窗；`clear()` 只把深度置 0 不清注册表 |
| 引用弹窗内编辑后正文仍是旧内容 | `PostItem` 的 `@Prop` 虽更新，但 `BBCodeContentView.nodes` 是普通字段、`cachedGroups` 只在 `aboutToAppear` 生成，弹窗没有 LazyForEach 键重建 | 弹窗 `Scroll` 内用 `ForEach`（键 `pid + uiRev`，附本地替换版本）重建 `renderPost` 子树 | 只替换 `@State post` 指望正文自动刷新；为刷新正文整页重建 |
| 离线存档引用弹窗查错页，或主楼提示不存在 | 引用头携带的是线上页码，`getSavedThreadResult` 却按存档页序读取 | 调用方传 `archiveStartPage`（存档 `startPage`），按 `archivePage = onlinePage - startPage + 1` 换算；主楼仅在存档从线上第 1 页起保存时可命中，越界明确提示未包含 | 把线上页码直接当存档页序；把存档页序写回引用头 |
| 引用弹窗内点赞/投票与页面实例状态分叉 | 弹窗复用完整可交互 `PostItem`，两边各持局部乐观状态 | 共享投票快照（`threadVoteVersion`）同步点赞/踩与分数，并通过 `QuoteDialogPostSync.updateVote` 回写弹窗楼层模型；投票帖用共享快照（`pollVoteVersion`）同步票数与已投状态；主动刷新/静默合并后用服务端分数与页面已投集合对账已有快照并递增版本号，主楼投票快照保留 `submitted` 更新票数；切帖/登出/清数据清空快照 | 用只读属性禁用互动（用户明确要求弹窗可正常点赞/踩与投票）；只放开按钮不做跨实例同步 |
| 刷新/静默合并后投票分数被旧快照盖住，或登录失效被广播成已投 | `PostVoteBar`/`PostPoll` 初始化与版本更新优先读快照，刷新后不更新快照；`PostPoll` 把「未登录」错误也标记已投并广播 | 合并成功后对已有 `VoteSnapshot` 写入服务端 `score/score_2` + 页面当前已投集合，对主楼已有 `PollVoteSnapshot` 用可解析的 `post.vote` 更新票数并保留 `submitted`，再递增版本号；没有快照的 pid 不创建；`PostPoll` 未登录仅提示、不标记已投/不发布快照；`VoteStore.reset` 清空 VoteSync 快照 | 刷新后只更新楼层模型不更新快照；为未投票 pid 强行创建快照；把 Token 失效当作已投广播 |
| 多页帖首页/中间页顶部下拉不触发刷新，或触发后跳到末尾 | 顶部条件要求 `displayPage === totalPages`，且刷新固定请求 `totalPages` | 顶部下拉只判断列表真正起点，刷新 `loadedPageStart` 原地合并、保留滚动位置 | 把顶部刷新绑定到末页；刷新统一请求末页 |
| 非末页刷新按钮只改总页数、内容不更新 | 旧 `refreshReplies` 在非末页 `updatePageCount` 后直接 break，响应被丢弃 | 按 `resolveRefreshPlan` 刷新可见页，`mergePage` 原地更新数据源与页数 | 请求后仅同步 `totalPages`；无请求时静默返回 |
| 滑页末页刷新/静默刷新后出现重复或重叠 pane、回退丢位置 | 把新增后续页追加进当前活动 pane，mgr 跨多页而 pane 单页；`restoreNeighbor` 只在非活动 pane 的 `onAppear` 调用 | 滑页/传统翻页只原地更新当前 pane 页并同步 `totalPages`，新页独立 pane warm/prepare 且防重；新增 `pendingRestore` 首次挂载无论 active 都恢复，保存/恢复 `space`，恢复前不写进度 | `onScrollIndex` 回写 `pane.page` 重建驻留 pane；依赖默认 start=0；只恢复非活动 pane |
| 旧刷新请求清掉新会话的刷新态或边缘提示 | 旧请求 `finally` 无条件清 `refreshingReplies` / `busyEdge` | `refreshToken` 在 REPLACE/切帖/离页递增并立即清状态，旧请求 finally 与 `handleListTouch` 清理按 token 守卫 | 只按分页代际判断；固定延时 |
| 斜向滑动两个方向都不响应 | `ReadingGesture` 方向锁定比例与 `updateSlide` 位移阈值不一致 | 共用 `isHorizontalSwipeDrag`（横移绝对值至少为纵移的 1.4 倍）判定横向，否则归入纵向；`vertical` 分支的 pull 直接按 top/bottom 计算，不再叠加 1.3 倍轴向阈值 | 两处各写一套阈值；在 vertical 分支保留 1.3 门槛 |
| 正文代码块/宽表无法横向滚动，手势被滑页抢走 | 父级 List 使用 `priorityGesture` 抢占子级内层横向 `Scroll` | 父级改用普通 `.gesture(...)`，默认子级优先，方向仲裁决定翻页或内层滚动 | 全局关闭滑页；移除内层 Scroll |
| 运行中切换楼层导航/左右滑动后滑页失败或邻页 pane 重叠 | 无缝窗口跨多页时 `preparePane` 被 `isPageLoaded` 拒绝；滑页残留邻页 pane 在无缝模式重叠 | 设置生效值改变递增 `threadPagingVersion`；`ThreadPanel` `@StorageProp @Watch` 对比上次生效 navMode/canSwipe（初始挂载只记基线），作废刷新/清 panes/锚点/请求并按当前 `displayPage`（clamp）`loadPosts(REPLACE)` 重建单页窗口；隐藏页面同样处理 | 只改设置不重建窗口；用 `mgr.isPageLoaded` 跳过重建；在 `onPageHide` 或 `aboutToAppear` 时暴力重载 |
| 恢复锚点 20ms 窗口内离页记错页，或离页后定时器改写状态 | `aboutToDisappear` 先清 pane 使 `isActivePaneRestoring()` 变假；恢复定时器只检查 `pane.mounted` | 先 `recordReadingProgress` 再 `clearSwipePages`；恢复定时器同时校验页面级 `paneRestoreToken`（REPLACE/切帖/离页/清 pane 递增）；锚点 pid 不在新 pane 时活动页重置 lastScrollStart/Center/End、displayPage、resumeSpace 并重新协调/记进度 | 先清 pane 再记进度；仅凭 `pane.mounted` 判活；沿用旧页索引 |
| 快速切帖后新帖点赞状态被旧帖记录覆盖，VoteSync delta 算错 | `loadPersistedVotes` 在 `await` 后直接写 `votedUpPids/votedDownPids`，无切帖/离页代际守卫 | await 前捕获 `voteLoadToken`/`tid`/`uid`，`onThreadChanged`/`aboutToDisappear` 递增 token；返回后任一不匹配或已登出即丢弃 | 只比较 tid 不设 token；在 `await` 后读 `this.threadTid` |
| 切后台/锁屏回来引用弹窗被关闭 | 平台 `onPageHide` 同时表示应用进入后台，旧实现在此关闭引用弹窗栈 | `MainPage.onPageHide` 只清选区；实际离页入口（AI `pushUrl` 的 `launchAiTask`、资料卡外部导航、活动栈变化、切帖、页面销毁）各自/统一关闭 | 在 `onPageHide` 关闭引用弹窗（会误切后台/锁屏） |
| 退出登录/清空浮层后引用弹窗注册表仍残留活动层 | `FloatingLayerStore.clear()` 直接置 `quoteDialogDepth = 0`，但注册表仍持有层 | `FloatingLayerStore.setQuoteDialogCleanup` 由 `QuotedFloorDialog` 模块注册，`clear()` 先调用 `closeAll()`（清注册表并重算深度）再清 stack；store 不反向 import UI | 由 store 直接 import 弹窗注册表；只置深度不关弹窗 |

## 8. 诊断与日志

使用：

```shell
hdc shell hilog -x -T ThreadPanel -v time
```

按一次完整交互的时间顺序检查：

| 日志 | 需要核对的事实 |
| --- | --- |
| `page-nav request` | 导航来源、目标页、边界修正和旧窗口 |
| `page-load start/response/commit/end` | 模式、请求页、服务端页、代际、提交窗口和 loading 状态 |
| `page-load stale` | 旧响应是否被正确丢弃 |
| `replace-edit-guard` | 窗口外编辑跨页 REPLACE 是否命中被编辑楼层、三态判定状态、目标页与代际 |
| `list lifecycle` | `List` 的卸载、重新挂载和待定位状态 |
| `list-nav prepared/schedule/applied` | 定位意图是否在挂载后执行 |
| `list-nav fallback` | 整页未命中 pid 后是否只发起一次兜底 |
| `quote-jump local` | 已加载目标是否走零请求页内定位 |
| `prepend-anchor prepared/restore/applied` | pid、前后索引、原 y、恢复偏移和代际 |
| `pane-anchor restore` | 滑页回退恢复的页码、pid、锚点 index 与短尾补白 space |
| `paging-mode normalize/defer` | 运行中切换翻页模式后的目标页、当前 displayPage、总页数与是否因加载中延后重建 |
| `page-edge next/previous` | 哪个可见范围触发了哪一相邻页 |
| `prefetch start/end` | 预取范围是否属于当前代际和窗口两侧 |

不要只看最终页码。大多数滚动故障来自“网络响应、响应式状态、组件挂载、布局完成、滚动回调”之间的先后关系。

## 9. 验证要求

### 9.1 自动验证

- API 26 debug HAP 构建通过。
- `ThreadPaginationUnit.test.ets` 通过，至少覆盖：相邻页提交、非相邻页拒绝、空页推进、pid 去重、双向扩展保持同代际；刷新计划（顶部/底部/按钮在无缝与滑页模式下的目标页与扩展策略）、`updatePageCount` 只增不减且不移动窗口、`mergePage` 刷新边界（窗口内页原地更新不追加、滑页末页刷新只同步总页数不推进窗口、无缝末页才追加相邻新页）；运行中热切换的纯逻辑（生效模式变化判定与当前显示页钳制）。
- 修改分页管理器时，新增或变更的不变量必须有对应单元测试；仅更新本文不算验证。

### 9.2 设备或模拟器验证

布局与视觉：

- 第 1 页起点的首帖完整位于标题区下方，标题模糊和偏色为零。
- 正文离开起点的第一个滚动增量即开始联动；不等待首项到达屏幕顶部。
- 进入标题区的正文可以辨识，标题底部无明显整块边界；回到起点后效果完全消失。
- 浅色、深色模式下的固定沉浸光感效果均符合第 6.3 节。
- 标题偏色层不影响帖子点击、返回和更多按钮。

分页与定位：

- 从第 1 页和任意中间页进入，向下追加、向上前插均连续。
- 上一页从缓存和网络两条路径提交时，锚点帖子均不跳动。
- 分页器跳到远页后定位页首，再向两侧滚动可继续扩展。
- pid 路由定位正确；正文引用弹窗保留列表位置，关闭嵌套引用可恢复上一层。
- 引用页码失效或目标删除时，兜底不循环，分页总数不会被单帖响应永久改写。
- 引用弹窗编辑不在当前窗口的楼层后跳到其所在页：服务端仍是旧缓存时页面与弹窗保持乐观正文；归一化/确认后页面与弹窗显示服务端实际正文；中途经过不含目标楼层的 REPLACE 页时保护不丢。
- 快速连续跳页时旧响应不会提交。
- 空页、全重复页和不足一整页的末页不会导致无限请求。
- `ThreadNavMode.PAGE` 不触发连续滚动预取和边缘加载。
- 运行中在设置页切换「无缝加载 / 传统翻页 / 左右滑动翻页」后返回帖子：停在当前页（或钳制后的有效页），滑页可正常准备相邻页，无缝模式无邻页 pane 重叠；被活动栈保留的隐藏帖子页同样生效。
- 滑页回退到已访问页后，在锚点恢复 20ms 窗口内离页：不写入错误页码的阅读进度，返回后无旧定时器导致的页码/滚动跳变；锚点楼层被删除时停在目标页页首并正常记录进度。
- 快速连续切帖：旧帖投票记录返回后不覆盖新帖点赞状态（VoteSync 增量正确）。
- 引用弹窗打开时切后台/锁屏再回来：弹窗仍保留；从 AI 任务入口 / 资料卡外链 / 活动栈跳转离开时引用弹窗被关闭且 `quoteDialogDepth` 正确；退出登录 / 清空浮层后注册表与深度均为 0。
- 列表顶部斜向（横移/纵移比 1.0–1.4）起手纵向拖动：方向锁归纵向时 pull 不再恒为 0，下拉刷新进度正常。

编译成功不能证明挂载时序、滚动坐标或设备材质效果正确；涉及这些内容的修改必须执行运行时验证。

## 10. 维护规则

- 修改数据窗口语义：同步更新 `ThreadPaginationManager`、分页单元测试和本文第 4 节。
- 修改列表结构或定位：重新验证所有索引入口、`REPLACE` 定位和前插锚点，不得只验证第 1 页。
- 修改标题高度、状态栏处理或 `contentStartOffset`：同步检查前插恢复公式和标题重叠公式，两者必须使用同一个 `H`。
- 修改 `TitleScrollEffect` 或 `PanelNavBar`：核对所有采用相同覆盖式列表模型的调用方，但不要把 Thread 的坐标假设扩散到不同布局。
- 新增日志应描述事务标识、代际、请求页、服务端页、窗口和 pid；不要依赖无法关联时序的散点文本。
- 修改正文图属性（`draggable` / `objectFit` / `borderRadius` / `aspectRatio` / `enableAnalyzer`）：
  三个面（正文图、`ImageViewer`、主题列表预览图）的"开 / 关"是**产品决策**，不是平台限制；
  `enableAnalyzer` 与 `draggable` 的并存语义见第 6.5 节，改任一项都要重新走一遍该节的真机清单。
- 只有实际产品契约或实现发生变化时才更新“不变量”；历史故障应记录在第 7 节，不应反向改写事实。

## 参考资料

- 华为开发者文档：[沉浸光感](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ui-design-hds-component-material)
- 华为开发者文档：[标题栏动态模糊](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ui-design-navigation-dynamic-blur)
- 华为开发者文档：[List](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-container-list)
- 华为开发者文档：[AI 识图](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/vision-imageanalyzer)（图片长按识图的平台能力、约束与设备支持）
- 本仓库调研：[图片长按识图完整方案](research/IMAGE_TEXT_RECOGNITION_GUIDE.md)

官方资料用于确定平台能力和设计方向；`20vp`、`32vp`、最大半径 `16`、颜色资源及具体材质参数均是本项目当前选择，应以仓库代码为准。
