# 正文跨容器长按选择（`SelectionContainer`）实现与验收指南

> **范围**：`BBCodeContentView` 的正文文本选区（跨 `Text` 节点连续选中 / 复制）。
> **落地决策**（2026-12-14 与需求方确认）：
>
> 1. **范围**：所有 `BBCodeContentView` 使用点统一启用（楼层正文、树回复、评论、热回复、私信、
>    资料页签名、编辑器预览）；楼层标题 / 时间 / 动作栏 / 签名外框保持独立，AI 对话
>    `MdNodesView` 不在本次范围。
> 2. **图片**：仅做文本跨选；图片继续走长按识图（`Image.enableAnalyzer`）与点击查看器，
>    不参与复制，不新增“复制图片”入口。
> 3. **边界**：白名单——正文类文字与折叠标题可复制；UI 提示 / 占位 / 符号 / 媒体组件文案全部排除。
> 4. **视觉**：选中高亮与手柄使用应用主题色 `app.color.primary`；菜单保持系统默认，不增加
>    “复制本楼”，不精简菜单。
> 5. **交互**：手动滚动（拖拽 / 惯性 / 滚动条）、离页、复用、切换内容即清选区；选区手柄拖到
>    屏幕边缘触发的自动滚动期间保留选区；点击图片、链接、折叠等动作先清选区再执行原动作。
> 6. **验收**：需求方已完成真机验收（主流程与跨屏自动滚动修复反馈通过）；第 5 节保留为回归清单，
>    未逐项勾选的边界场景仍建议在后续改动时复核。复审发现与后续项见 §7。

---

## 0. API 与版本依据

- 本地 SDK：`C:\Program Files\Huawei\DevEco Studio\sdk\default`（API 26 / HarmonyOS 26.0.0）。
- 跨节点选择组件：`@ohos.arkui.components.SelectionContainer.d.ts` / `@kit.ArkUI` 导出，
  全部接口 `@since 26.0.0`；本工程 `build-profile.json5` 的 `targetSdkVersion` 与
  `compatibleSdkVersion` 均为 `26.0.0`，**无需版本守卫**。
- 官方文档：[SelectionContainer API 参考](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-basic-components-selectioncontainer)、
  [文本显示 · 跨节点选中](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-common-components-text-display)。
- 关键约束（官方文档）：
  - 仅 `Text` 组件中的文本内容参与跨节点选中与文本拼接；非 `Text` 子组件不参与；
  - 默认布局为 `Stack`，需在内部放 `Column` / `Row` 等布局容器；
  - `Text` 显式设置 `copyOption` 时优先使用子组件配置，未设置时继承容器（容器默认 `InApp`）；
  - 跨节点复制仅文本；`textJoinStyle` 默认 `NEWLINE`（不同 `Text` 间用 `\n` 连接）；
  - `Repeat` 下的文本不支持跨节点选中；本项目正文统一用 `ForEach`，不受此限制；
  - 不支持选中拖拽、不显示放大镜；`List` / `LazyForEach` / 嵌套 `Scroll` / 自定义组件内文本
    等行为官方未逐项说明，列入验收重点。

---

## 1. 架构与文件

**不改渲染模型**：保留 `Column + 块级容器 + 每块 Text` 结构，只在 `BBCodeContentView` 根
`Column` 外包装 `SelectionContainer`；不再考虑压成单 `Text`（会丢图片块、代码/宽表横向滚动、
表格网格、折叠交互、引用边框等）。

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/common/components/BBCodeContentView.ets` | 根部包 `SelectionContainer`；主题色；选区状态与触摸/动作互斥；全部 `Text` 显式声明 `copyOption`；代码块/宽表横向滚动按来源清理文本选区 |
| `entry/src/main/ets/common/components/bbcode/BBCodeSelectionSession.ets` | 新增：正文文本选区会话登记表（仿 `ImageAnalyzerSession`），提供 `register/unregister/dismiss/hasActive`、`dismissContentSelections` 与按 `ScrollSource` 分流的滚动清理 |
| `entry/src/main/ets/common/media/AudioPlayer.ets`、`MutedVideo.ets` | 播放器内部文案显式 `CopyOptions.None` |
| `entry/src/main/ets/pages/ThreadPanel.ets`、`ThreadTreePanel.ets`、`MessageDetailPanel.ets`、`ProfilePanel.ets` | 手动滚动（`onWillScroll`）清文本选区；`onDidScroll` 只清识图选区；离页/切换帖子/会话/用户调用 `dismissContentSelections()` |
| `entry/src/main/ets/pages/ActivityRouter.ets`、`MainPage.ets`、`store/FloatingLayerStore.ets` | 路由入栈/出栈/替换、路由 `pushUrl` 隐藏主页面、浮层压栈时调用 `dismissContentSelections()`（复审补充） |
| `entry/src/main/ets/common/components/PostItem.ets` | `aboutToReuse` 时清理内容选区 |
| `entry/src/main/ets/common/components/BBCodePreviewPane.ets` | 预览区自身 `Scroll` 手动滚动时清理文本选区（自动滚动保留） |
| `entry/src/test/BBCodeSelectionSession.test.ets`、`List.test.ets` | 新增选区会话纯逻辑回归测试并注册 |

**选区与识图互斥**：

- 文本选区建立（`onTextSelectionChange` 非空）时：`dismissAnalyzerSessions()` + 清掉其它正文组件的文本选区，再登记本组件；
- 图片识图会话建立（`beginAnalyzerSession`）时：`dismissTextSelections()`；
- `SelectionContainer` 管理的正文选区同一时刻只保留一份（跨楼层 / 跨正文组件互斥）；**正文外
  独立可选 `Text`**（楼层标题、折叠态签名预览、树节点标题等）不走本登记表，见 §4.10。

**不注册 `LongPressGesture`**：沿用 `onTouch` 计时与 `SelectionContainer` 系统手势，不新增手势竞争面。

---

## 2. 复制边界（显式白名单）

容器 `.copyOption(CopyOptions.LocalDevice)` 保证跨节点复制开启；**每个 `Text` 都显式声明**
`copyOption`，子组件配置优先。后续在正文新增 `Text` 必须显式声明，不要依赖容器继承。

### 可复制（`LocalDevice`）

| 内容 | 位置 |
|---|---|
| 正文内联组：普通文字、粗体/斜体/下划线/删除线/颜色/字号/字体/上下标、链接显示文字、@提及、`\n` | `RenderChildren` 主 `Text` |
| 引用头、引用正文 | `RenderQuoteHeader` / `RenderChildren` |
| 回复引用头 | `RenderReplyRef` → `RenderChildren` |
| 标题、段落、对齐块、样式块、浮动块 | 均走 `RenderChildren` |
| 代码块全文 | `RenderCode` |
| 列表项文字（不含项目符号） | `RenderList` → `RenderChildren` / 空项兜底 `Text` |
| 警告块文字 | `RenderWarn` / `RenderChildren` |
| 相册标题及相册内文字 | `RenderAlbum` / `RenderChildren` |
| 表格单元格文字 | `RenderTableLayout` → `RenderChildren` |
| 折叠块标题 | `RenderCollapse` 的 `Text(node.title)`（本次新增） |

### 显式排除（`CopyOptions.None`）

| 排除项 | 位置 |
|---|---|
| 折叠箭头 `▾` / `▸`、“点击展开” | `RenderCollapse` |
| 列表项目符号 `•` / `◦` / `▪` | `RenderList` |
| 被动式图片占位提示“点击查看图片 / 点击查看动态照片” | `RenderImageContent` |
| 黑名单引用提示“该用户已被屏蔽” | `RenderQuote` |
| `[Flash 内容]`、`骰子` | `RenderBlockNode` |
| 音频“加载失败”、播放时间 `当前 / 总时长` | `AudioPlayer` |
| 视频“动图加载失败” | `MutedVideo` |

### 不参与复制

- 图片块、动态照片、视频、音频、相册图片：不是 `Text`；复制结果为纯文本，不含媒体；
- 表情 `ImageSpan`：无文本内容，预期不进入复制结果；资源缺失时退化为 `Span('[表情:cat:code]')`
  会被当作文本复制（UI 验收确认）；
- 链接复制只含显示文字，不含 `href`；
- 表格 / 代码等块间会按 `NEWLINE` 插入换行；**不保留**表格行列、代码高亮等富文本结构；
- 单元格尾随 `Text("\n")` 等纯换行 `Text` 仍参与拼接，复制表格文本可能出现额外空行（验收确认，
  必要时另做复制策略，不在本次范围）。

### 2.1 正文外独立可选 `Text`（2026-12-14 第一批）

正文之外另有独立 `Text.copyOption(CopyOptions.LocalDevice) + draggable(false)` 白名单，**不经过
`SelectionContainer`，也不登记选区会话**（清理边界见 §4.14）。接入原则：只对**无父级 `onClick`**
的字段直接加属性（与既有楼层标题 / 签名预览 / 资料卡用户名 UID 先例一致）；位于整卡 / 整行点击内的
字段（主题与搜索、历史、收藏标题、列表 UID、通知、收藏夹名与关键词等）留待真机验证手势或改行级
复制入口，本轮不接。

| 范围 | 位置 | 内容 |
|---|---|---|
| 帖子内 | `PostPoll` 选项标题；`PostComments` / `HotRepliesSection` 的作者名与备注（`AnonymousName` 显式传 `copyable: true`） | 楼主投票选项、评论 / 热回复昵称与本地备注 |
| 资料 | `ProfilePanel` 用户名 / UID / 头衔 / 荣誉 / 备注；`ProfileCardPopup` 头衔 / 荣誉、备注、签名预览 | 与资料卡既有用户名 / UID 对齐；资料卡签名是纯 `Text` 预览 |
| 错误 / 排障 | `ErrorStateView`（`PageStateView`）错误文案；`DataManagementPanel` 迁移明细 / 健康错误 / 传输历史 / 调度失败 / hint / 存储统计 / 导入计划；`AiSettingsPanel` 测试结果、模型拉取信息、端点与请求预览；`AiChatPage` notice / 证据行 / 工具摘要；`LoginPage` 错误；`SaveThreadDialogs` 加载错误与主题标题；`ThreadTrackDialogs` 最近检查失败 | 排障反馈与数据留存 |
| 私信 | `MessageDetailPanel` 对方发送者名 | 正文已由 `BBCodeContentView` 覆盖 |

不在此列：按钮 / 菜单 / 标签 / 计数 / 时间 / 状态 / 占位 / 静态说明、所有输入框、已有整条复制入口、
页面标题、流式尾部，以及 `AnonymousName` 的 `(匿名)` / `禁言中` 徽章。`maxLines` 截断字段只能选到
可见部分（SDK 选区忽略截断区）；`🔒 ` / `实际请求：` / `(备注)` 等前缀会一并复制。

---

## 3. 选区生命周期与清理

API 26 默认 `TextSelectionClearPolicy.KEEP_SELECTED_TEXT_ON_EXTERNAL_TOUCH`：系统不会因点击
外部自动清选区。因此显式清理：

| 触发 | 清理入口 |
|---|---|
| 楼层 List / 树 List / 私信 List / 资料页 `Scroll` **手动滚动**（`DRAG` / `FLING` / `SCROLL_BAR*`） | `onWillScroll` → `dismissTextSelectionForScrollSource(source)` → 清文本选区 |
| 楼层 List / 树 List / 私信 List / 资料页 `Scroll` 任意滚动（含选区自动滚动） | `onDidScroll` → **仅** `dismissAnalyzerSessions()` 清识图选区，不动文本选区 |
| 选区手柄拖到屏幕边缘触发的**自动滚动**（`OTHER_USER_INPUT`，源码 `SCROLL_FROM_AXIS`） | **保留文本选区**（`onWillScroll` 按来源跳过） |
| 代码块、宽表横向 `Scroll` 手动滚动 | `onWillScroll` → `dismissTextSelectionForScrollSource(source)`；`onDidScroll` 仅清识图选区 |
| 编辑器预览区 `Scroll` 手动滚动 | `onWillScroll` → `dismissTextSelectionForScrollSource(source)` |
| 路由入栈 / 出栈 / 替换（覆盖页面） | `ActivityRouter.onActivityStackChanged` → `dismissContentSelections()` |
| 路由 `pushUrl` 隐藏主页面（如 AI 总结） | `MainPage.onPageHide` → `dismissContentSelections()` |
| 浮层压栈（资料卡 / 图片查看器 / 回复 / 发帖） | `FloatingLayerStore.push` → `dismissContentSelections()` |
| 离页（Thread / ThreadTree / MessageDetail / Profile） | `aboutToDisappear` 首行 → `dismissContentSelections()` |
| 切换帖子 / 私信会话 / 用户 | `onThreadChanged` / `onMidChanged` / `onUidChange` → `dismissContentSelections()` |
| 列表项复用 | `PostItem.aboutToReuse` → `dismissContentSelections()` |
| 正文内点击图片（含被动占位、动态照片角标/播放器） | `handleImageTap` 首行 / 角标点击 → `dismissTextSelections()` |
| 正文内点击链接 / Flash | `handleLinkTap` → 先清选区再 `onLinkClick` |
| 点击折叠块 | 先清选区再展开/收起；长按选字抬手触发的误点击被吞掉 |
| 组件销毁 | `aboutToDisappear`：有选区时先 `clearTextSelection()` 清系统选区并退场；无选区仅退场 |

**根容器 `onContentTouch` 的抬手规则**（避免误清新选区）：

- 按下时快照"是否已有文本选区"（含其它正文组件）与两个本次触摸标记；
- 抬起且触摸不是起始于图片时：按原有逻辑清识图选区；仅当"按下前已有选区 **且** 本次触摸没有改变
  选区"才 `dismissTextSelections()`（纯点击别处）；
- 长按新建选区、拖动选区手柄、重新长按选词都会改变选区或按下时无选区，抬手不清；
- 图片起始的触摸让位给图片点击/识图；图片点击路径内部清文本选区；识图建立时清文本选区；
- 长按文字期间若系统仍派发 `Span.onClick` / 折叠行 `onClick`，通过 `selectionCreatedInTouch`
  吞掉这一次点击，防止刚建立的选区被跳转/折叠动作清掉。

### 3.1 为什么滚动不能无差别清选区（跨屏选择修复）

**现象**：长回复超过一屏时，长按选字拖到屏幕边缘不会自动滚动继续选，一到边界选区就被取消。

**系统能力**：ArkUI 的 `SelectionContainer` 原生支持"拖选区手柄到边缘时自动滚动父滚动容器"：
`selection_select_overlay.cpp` 的 `onHandlePanMove` → `SelectionContainerPattern::TriggerScrollableParentToScroll`
→ `ScrollablePattern::HandleOnDragStatusCallback` → 热区滚动 `HotZoneScroll` →
`UpdateCurrentOffset(offset, SCROLL_FROM_AXIS)`，在 JS 侧映射为 `ScrollSource.OTHER_USER_INPUT`
（`ConvertScrollSource`：`SCROLL_FROM_AXIS → OTHER_USER_INPUT`）。也就是说 List / Scroll 会收到
来自选区自动滚动的滚动回调。

**根因**：首版为了"滚动即清选区"，在宿主 `onDidScroll` 里统一调用 `dismissContentSelections()`。
自动滚动第一帧触发 `onDidScroll` 时就把文本选区清掉，选区 overlay 随之关闭，自动滚动也失去
触发者——表现就是"到边界取消、无法跨屏继续选"。

**修正**：

- 文本选择清理改走 `onWillScroll` 的 `ScrollSource` 判断：只在手动拖拽 / 惯性 / 滚动条
  （`DRAG` / `FLING` / `SCROLL_BAR` / `SCROLL_BAR_FLING`）时清；自动滚动（`OTHER_USER_INPUT`）、
  程序化滚动（`SCROLLER*`）、回弹（`EDGE_EFFECT`）不清。
- `onDidScroll` 只保留 `dismissAnalyzerSessions()`（图片识图选区）；它不再触碰文本选区。
- 手工滚动列表时仍会清文本选区，符合"手动滚动清、选区自动滚动留"的体验。

**注意**：自动滚动由选区**手柄拖动**路径（`onHandlePanMove`）触发；验收时优先验证"拖选区手柄到
上下边缘"。若长按后直接拖动正文在系统层也走同一路径则应同样生效。若目标系统版本未实现该自动滚动
（或来源映射不同），需回退到"滚动一律不清文本选区"，或补充"全选 / 复制本楼"入口，见 §4。

---

## 4. 已知限制与残余风险

1. **官方未说明的交互**：`SelectionContainer` 与 `Image.enableAnalyzer` 长按识图、`Span.onClick`、
   折叠行 `onClick`、`List` 滚动拖选、嵌套横向 `Scroll`、`LazyForEach` 复用的仲裁；代码已做保守
   处理；主流程已由需求方真机验收，以下系统未公开行为与边界仍需回归确认。
   **跨屏自动滚动**依赖 §3.1 的系统能力与 `ScrollSource` 映射（源码存在、官方文档未列明），
   需求方已验收通过；后续系统升级时需回归"拖手柄到边缘能自动滚并继续选"。
2. **正文外点击**：楼层标题、时间、动作栏等不属于 `BBCodeContentView`，不经过其 `onContentTouch`；
   复审后已通过路由栈变化、`MainPage.onPageHide`、浮层压栈覆盖资料卡 / 查看器 / 回复 / 发帖 / AI 页等
   入口（§4.12）；**不经过路由或浮层**的正文外动作（投票、朗读、系统分享等）仍未逐一清理，且正文外
   独立 `Text` 见 §4.14。若后续发现选区残留，可在对应动作回调补 `dismissContentSelections()`。
3. **自定义组件内文本**：`AudioPlayer` / `MutedVideo` 的文案已显式 `None`；`SelectionContainer`
   是否递归收集自定义组件内 `Text` 官方未说明。
4. **`ForEach` vs `Repeat`**：正文用 `ForEach`；若以后改 `Repeat`，跨节点选中会失效（官方约束）。
5. **主题色**：`selectedBackgroundColor(AppColors.primary)` 依赖官方“完全不透明颜色默认取 20% 不透明度”
   的规则；亮/暗主题实测高亮可读性。
6. **触控反馈**：工程未申请 `ohos.permission.VIBRATE`，`enableHapticFeedback(false)` 显式关闭；
   如需震动反馈，应先补权限再打开。
7. **性能**：每个 `BBCodeContentView` 新增一层 `SelectionContainer`；长帖（多图/多表格/多评论）
   需关注首帧与滚动帧率。
8. **无 UI 自动化**：本项目不运行 UI 自动化；选区交互只能人工验收。
9. **复用与自动滚动的潜在冲突**：`PostItem.aboutToReuse` 目前会全局清内容选区；当前仓库没有
   `@Reusable` 组件，该回调实际不会触发。若后续启用组件复用，需改为只清本楼选区，避免自动滚动
   过程中回收别的楼层而误清当前选区。
10. **外接键鼠滚动（2in1 / 平板）**：`ScrollSource.OTHER_USER_INPUT` 同时包含鼠标滚轮 / 键盘输入
    （SDK 枚举语义）与选区自动滚动（`SCROLL_FROM_AXIS`），二者在 JS 侧不可区分。为保住已验收的
    自动滚动，当前只对 `DRAG` / `FLING` / `SCROLL_BAR*` 清理文本选区，因此**外接键鼠滚轮 / 方向键
    滚动不会清文本选区**；触屏不受影响。需求方已确认接受为已知限制。
11. **代码块 / 宽表内选区跨屏自动滚动**：`SelectionContainer` 按“选区端点最近的滚动祖先”选择
    自动滚动目标（上游 `FindNearestScrollable`）；代码块 / 宽表文字最近的可滚动祖先是内层横向
    `Scroll`，拖手柄到上下边缘可能只滚横向 `Scroll`、带不动外层 `List` 纵向滚动。属上游系统按最近
    可滚动祖先仲裁的限制；需求方已确认按系统限制记录、不改代码（若真机复现再补充证据 / 反馈），
    不应为此移除代码块 / 宽表横向滚动。
12. **压栈覆盖 / 浮层 / 正文外动作**：`ActivityRouter` 用 `Stack` 保留全部入栈页面，覆盖时旧页不销毁、
    `aboutToDisappear` 不执行；复审后已补：
    - 路由入栈 / 出栈 / 替换：`ActivityRouter.onActivityStackChanged` 清选区；
    - 路由 `pushUrl` 隐藏主页面（如 AI 总结）：`MainPage.onPageHide` 清选区；
    - 浮层压栈（资料卡 / 图片查看器 / 回复 / 发帖）：`FloatingLayerStore.push` 清选区。
    **仍不覆盖**不经过路由或浮层的正文外动作（投票、朗读、系统分享等）；这些入口如需清理，后续在对应
    动作回调补 `dismissContentSelections()`。
13. **内容重载 / 程序化滚动**：跳楼、恢复阅读位置、锚点补偿、私信重载 / 发送后重载、资料刷新等
    程序化滚动（`SCROLLER*` / `EDGE_EFFECT`）不会清文本选区；内容替换入口也未逐一补清理。是否要求
    “切换内容即清”需求方已确认暂不进入下一轮；保留为已知限制，必要时再在具体重载 / 定位入口显式调用
    `dismissContentSelections()`。
14. **正文外独立可选 `Text`**：楼层标题、折叠态签名预览、树节点标题，以及 §2.1 第一批新增的
    错误详情 / 诊断行 / 资料字段 / 投票选项 / 评论热回复昵称备注 / 私信发送者名等，都是独立的
    `Text.copyOption(LocalDevice)`，不在 `SelectionContainer` 内，也不登记文本选区会话；它们不参与
    “滚动 / 离页 / 点别处”清理，且与正文选区能否并存需真机确认。按决策 1 保持独立；若需统一清理需
    另行评估。
15. **触摸状态机边界**：长按已有选区但选区范围未变化、单击已选链接触发非空 `onTextSelectionChange`、
    键盘 Enter / 无障碍点击、`Cancel` 等路径未逐项验证；当前用“按下前是否有选区 + 本次触摸是否改变
    选区 + 长按新建标记”规避；需求方已确认暂不加固，保留为回归观察项，若实测出现误清 / 误吞点击再加
    按下时长阈值与纯逻辑单测。

---

## 5. 人工验收清单（回归参考）

> 需求方已真机验收主流程与跨屏自动滚动修复；以下条目保留为回归参考，未逐项确认的场景视为未验证。
> 验收环境：系统 API 26 及以上（`SelectionContainer` 最低要求）。建议同时覆盖亮/暗主题与长帖。

### 5.1 基础跨节点选择

- [ ] 长按正文第一段 → 拖动选区跨到下一段 → 可连续选中；复制结果按顺序以换行拼接。
- [ ] 选区跨图片：图片前后文字可连续选中；复制结果不含图片；图片长按识图未被文字选区误触。
- [ ] 选区跨引用块（引用头 + 引用正文 + 引用外正文）、跨回复引用头。
- [ ] 选区跨代码块、跨列表项、跨表格单元格；复制文本顺序与视觉顺序一致。
- [ ] 选区跨折叠块标题与展开后的正文；折叠标题可复制。
- [ ] 标题、警告块、相册标题、`[align]`/`[float]` 内文字可选中。

### 5.2 排除项

- [ ] 折叠箭头 / “点击展开”不可选中、不进入复制文本。
- [ ] 列表项目符号不可选中、不进入复制文本（只有项文字进入）。
- [ ] 被动式图片占位提示“点击查看图片 / 动态照片”不可选。
- [ ] “该用户已被屏蔽”、`[Flash 内容]`、“骰子”不可选。
- [ ] 音频播放时间 / “加载失败”、视频“动图加载失败”不可选。
- [ ] 表情 `ImageSpan` 不产生文字；降级 `[表情:...]` 行为符合预期。

### 5.3 交互与手势

- [ ] 图片长按识图正常；识图选区与文字选区互斥，不出现同时存在。
- [ ] 图片单击：选区存在时先清选区；查看器正常打开；识图选区仍遵守“第一次点击只取消选取态”。
- [ ] 链接单击：选区存在时先清选区再跳转；长按链接文字只选字、不跳转。
- [ ] 折叠块：单击展开/收起正常；长按标题选字不触发展开/收起。
- [ ] 点击正文内空白 / 其它文字：文本选区清除；拖动选区手柄 / 重新长按选词不误清。
- [ ] 长按不同楼层的文字：旧选区被新选区替换；不同正文组件不会同时保有选区。

### 5.4 生命周期与清理

- [ ] 手动滑动列表（拖拽 / 惯性）即清文本选区；返回列表/切换帖子/切换私信会话/切换用户无残留选区。
- [ ] 代码块 / 宽表横向滚动、预览区手动滚动清理文本选区。
- [ ] 选区手柄拖到边缘触发的自动滚动期间**不**清文本选区、不出现"到边界即取消"。
- [ ] 列表项复用后旧选区不跟到新内容；页面销毁后无异常。
- [ ] 评论区、热回复、私信正文、资料页签名、编辑器预览均具备跨段选择且互不串楼。
- [ ] 点击正文外（楼层标题/动作栏）若发现选区残留，记录并决定是否追加页面级清理。

### 5.5 视觉、菜单与性能

- [ ] 选区高亮与手柄为应用主题色（亮/暗主题均清晰可辨）。
- [ ] 系统菜单“复制 / 全选”等可用；全选只包含白名单文本。
- [ ] 复制结果中表格/代码的空行与拼接顺序可接受。
- [ ] 长帖（多图、多表格、多折叠、多评论）滚动/长按无明显卡顿或内存异常。

### 5.6 跨屏长回复（自动滚动专项）

- [ ] 找一条超过 2 屏的长回复，长按选字后拖动选区手柄到屏幕下边缘：列表自动向下滚动，
  选区连续扩展到屏幕外文本；继续拖到上边缘可反向滚动。
- [ ] 自动滚动过程中选区不消失、手柄跟随；抬手后系统菜单仍可复制，复制内容包含跨屏选中的文本。
- [ ] 滚动到回复末尾自然停止；不会在边界处把选区清掉。
- [ ] 在代码块 / 宽表内拖选区手柄到横向边缘时，对应的横向 `Scroll` 能自动滚动（若系统未支持，
  记录为系统限制）。
- [ ] 跨屏选择期间若同时触发列表加载下一页/插入数据，选区仍保持稳定（如被重建则记录）。

### 5.7 正文外独立可选 `Text`（第一批，2026-12-14 扩展）

> 以下为 §2.1 独立 `copyOption` 点位的人工验收项；选区清理边界仍按 §4.14（不登记、不随滚动 / 离页清理）。

- [ ] 错误页（`ErrorStateView`）、数据管理诊断行、AI 测试结果 / 端点 / 工具摘要 / notice、登录错误、
      保存 / 跟踪弹窗错误与标题：长按可选字并复制到其他应用。
- [ ] 投票选项标题长按只选字，左侧复选框仍可正常勾选 / 提交；票数、百分比、`✓`、序号不可选。
- [ ] 个人页 / 资料卡的用户名、UID、头衔、荣誉、备注、签名预览可长按选字；头像、动作栏、备注编辑入口点击照旧。
- [ ] 评论 / 热回复的昵称与备注可长按选字，长按不误弹资料卡；头像点击开资料卡照旧。
- [ ] 私信发送者名可长按选字，正文跨节点选择与回复输入框不受影响。
- [ ] 截断字段（保存弹窗主题标题、AI 工具摘要、DeepSeek 端点、实际请求、搜索端点预览）只复制到可见部分。
- [ ] 独立 `Text` 选区在滚动 / 离页后的残留表现按 §4.14 已知边界记录；若新增点位出现明显残留，
      再评估统一清理方案。

---

## 6. 自动化验证现状

- **Hypium Local Test**：新增 `BBCodeSelectionSession.test.ets`，覆盖登记 / 注销 / 活动状态 /
  批量清理 / 句柄隔离 / 回调内重入 / 与识图会话组合清理与隔离，以及**滚动来源策略**（自动滚动
  `OTHER_USER_INPUT` 保留选区、手动 `DRAG` / `FLING` / `SCROLL_BAR*` 清选区、程序化 `SCROLLER*`
  保留选区）；已注册到 `List.test.ets`。复审小修后全量 **954** 例通过（Failure / Error 为 0，
  其中 `bbCodeSelectionSession` 15 例）。
- **HAP 构建**：`assembleHap`（debug）通过。
- **真机验收**：需求方反馈主流程与跨屏自动滚动修复验收通过；§5 未逐项勾选场景视为未验证。
- **未覆盖**：`SelectionContainer` 真实的选区、手势、滚动、复用与视觉表现不在 Hypium 能力内，
  必须按第 5 节人工验收。
- **2026-12-14 第一批正文外独立可选 Text 扩展**：仅新增 `Text.copyOption(LocalDevice)` 属性，
  无逻辑改动；`assembleHap`（debug）通过，未新增 Hypium 用例；§5.7 所列长按 / 手势 / 清理表现
  待真机验收（§4.14 已知边界不变）。

---

## 7. 复审记录（2026-12-14）

需求方真机验收通过后完成一次独立复审（需求覆盖 + 代码级）。结论：在已确认决策与验收范围内
无 P0/P1 阻塞缺陷；触屏主路径与跨屏自动滚动成立。复审发现与处置：

复审后决策（2026-12-14）：补路由与浮层覆盖清理；外接键鼠限制接受；代码块 / 宽表按系统限制记录、
不改代码；其余 P2/P3 暂不进入下一轮；验收记录按“主流程 + 跨屏自动滚动已验收、其余未逐项确认”回写。

| 级别 | 发现 | 处置 |
|---|---|---|
| P1 | 外接键鼠滚轮 / 键盘滚动与选区自动滚动同为 `OTHER_USER_INPUT`，不会清文本选区（§4.10） | 已记录为已知限制；需求方确认接受 |
| P1 | 代码块 / 宽表内选区拖到上下边缘可能只滚内层横向 `Scroll`、不带外层 `List`（§4.11） | 已按系统限制记录，不改代码（需求方确认）；真机复现再补充证据 |
| P2 | `ActivityRouter` 入栈覆盖不触发 `aboutToDisappear`，正文外点击 / 浮层 / 动作可能残留选区（§4.12） | **已按决策实施**：`ActivityRouter.onActivityStackChanged` + `MainPage.onPageHide` + `FloatingLayerStore.push` 清选区；不经过路由/浮层的动作仍为残余，待真机回归 |
| P2 | 内容重载 / 程序化滚动（跳楼、锚点补偿、私信重载等）不清选区（§4.13） | 需求方确认暂不进入下一轮；保留记录 |
| P2 | 正文外独立可选 `Text`（标题 / 折叠签名预览 / 树节点标题）不在会话登记与清理体系（§4.14） | 按决策保持独立；文档明确边界，互斥表现待真机确认 |
| P2 | 触摸状态机边界（长按已有选区范围未变、键控 / 无障碍点击、`Cancel`）（§4.15） | 核心触屏路径已验收；需求方确认暂不加固，保留回归观察 |
| P2 | 组件销毁只注销会话、未主动清系统选区 | **已修**：`aboutToDisappear` 有选区时先 `clearTextSelection()`，覆盖签名收起 / 内容重建 / 列表回收 |
| P3 | 测试用例结束遗留全局会话；`FLING` / `SCROLL_BAR*` 未断言 | **已修**：用例尾部复位登记表，补 `FLING` / `SCROLL_BAR` / `SCROLL_BAR_FLING` 用例 |
| P3 | 指南验收状态滞后、`dismissContentSelections` 调用方注释不准确 | **已修**：回写验收范围、限制与调用方说明 |
| P3 | `SelectionContainerAttribute` 看似未使用 | **保留**：ArkUI 编译器解析组件生成的类型引用必需（删除会编译失败），已加注释说明 |
| P3 | copyOption 白名单为“忘写即放行”（容器 `LocalDevice`） | 已记录维护约定；当前正文内 14 处 `Text` 与媒体组件内 3 处文案均显式声明、无遗漏 |
| P3 | `PostItem.aboutToReuse` 当前无 `@Reusable` 不触发；未来启用时需只清本楼（§4.9） | 已记录，暂不扩大改动 |
