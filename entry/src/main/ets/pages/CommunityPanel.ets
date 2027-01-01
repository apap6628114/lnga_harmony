import { NotificationButton } from '../common/components/PanelNavBar'
import { appStore } from '../store/AppStore'
import type { AuthState } from '../store/AuthStore'
import { FavBoard } from '../model/SocialEntries'
import { routerStore, RouterStoreClass, Screen } from '../store/RouterStore'
import { AppColors } from '../common/constants/Constants'
import { NGA_IMG4_BASE } from '../common/constants/NgaDomains'
import { CategoryDataSource, SidebarDataSource, SidebarSection, SidebarBoardItem } from '../common/datasource/LazyDataSource'
import type { Category, BoardContent } from '../model/Forum'
import { Avatar } from '../common/components/Avatar'
import { BoardIcon } from '../common/components/BoardIcon'
import { SidebarFooterComponent } from '../common/components/SidebarFooterComponent'

/** 缩放文字的字号下限（vp）：列表字号调到 12 档时辅助文字仍保持可读。 */
const MIN_UI_TEXT_SIZE: number = 11

@Component
export struct CommunityPanel {
  @StorageProp('topicFontSize') topicFontSize: number = 15

  /** 线性缩放尺寸（布局 / 图标）：继续按 topicFontSize / 15 线性缩放，文字字号请用 textSize。 */
  private boardSize(base: number): number {
    return base * this.topicFontSize / 15
  }

  /**
   * 语义文字字号：随列表字号线性递增（大字号档位不受影响），但辅助文字不低于
   * MIN_UI_TEXT_SIZE（约 11vp）。布局尺寸仍走 boardSize，不因字号下限被放大。
   */
  private textSize(base: number): number {
    return Math.max(this.boardSize(base), Math.min(base, MIN_UI_TEXT_SIZE))
  }

  @State isLoading: boolean = true
  @State loadError: string = ''
  @State favoritesList: FavBoard[] = []
  @State selectedSectionId: string = ''
  @State private router: RouterStoreClass = routerStore
  @State private authState: AuthState = appStore.auth
  @Prop currentBreakpoint: string = 'sm'
  @StorageProp('statusBarHeight') statusBarHeight: number = 0
  @StorageProp('favVersion') @Watch('onFavVersionChange') favVersion: number = 0
  @StorageProp('catVersion') @Watch('onCatVersionChange') catVersion: number = 0
  categories: Category[] = []
  private categoriesDataSource: CategoryDataSource = new CategoryDataSource()
  private sidebarDataSource: SidebarDataSource = new SidebarDataSource()
  /** 收藏板块内容版本号：收藏列表变化时递增，驱动侧边栏 LazyForEach 键值变化重建收藏分区。 */
  private favRev: number = 0

  aboutToAppear(): void {
    appStore.refreshUnreadCount()
    this.syncFavorites()
    this.syncCategories()
    this.ensureSelectedSection()
    appStore.ensureCategories()
  }

  private onFavVersionChange(): void {
    this.syncFavorites()
    this.rebuildSidebarSections()
    this.ensureSelectedSection()
  }

  private onCatVersionChange(): void {
    this.syncCategories()
    this.ensureSelectedSection()
  }

  private syncCategories(): void {
    this.categories = appStore.cachedCategories
    this.categoriesDataSource.replaceAll(this.categories)
    this.rebuildSidebarSections()
    this.loadError = appStore.categoriesError
    if (this.categories.length > 0 || appStore.categoriesLoaded) {
      this.isLoading = false
    }
  }

  /** 确保 selectedSectionId 指向有效分区，当数据为空时置空提前返回 */
  private ensureSelectedSection(): void {
    if (this.favoritesList.length === 0 && this.categories.length === 0) {
      this.selectedSectionId = ''
      return
    }
    if (this.selectedSectionId !== '' && this.selectedSectionId !== '__fav__') {
      const found = this.categories.some((cat: Category) => cat.id === this.selectedSectionId)
      if (found) return
    }
    if (this.selectedSectionId === '__fav__' && this.favoritesList.length > 0) return
    if (this.favoritesList.length > 0) {
      this.selectedSectionId = '__fav__'
    } else if (this.categories.length > 0) {
      this.selectedSectionId = this.categories[0].id
    }
  }

  private syncFavorites(): void {
    this.favoritesList = [...appStore.settings.favorites]
    this.favRev++
  }

  private hasSections(): boolean {
    return this.favoritesList.length > 0 || this.categories.length > 0
  }

  private retryCategories(): void {
    this.isLoading = true
    this.loadError = ''
    appStore.ensureCategories()
  }

  private rebuildSidebarSections(): void {
    const prevCollapsed = new Map<string, boolean>()
    const count = this.sidebarDataSource.totalCount()
    for (let i = 0; i < count; i++) {
      const s = this.sidebarDataSource.getData(i)
      prevCollapsed.set(s.id, s.collapsed)
    }
    const sections: SidebarSection[] = []
    if (this.favoritesList.length > 0) {
      const favItems: SidebarBoardItem[] = []
      for (const fav of this.favoritesList) {
        favItems.push({ fid: fav.fid, stid: fav.stid, name: fav.name })
      }
      sections.push({
        id: '__fav__', name: '收藏板块', items: favItems, collapsed: false, collapsible: false, rev: this.favRev
      })
    }
    for (const cat of this.categories) {
      const boards: SidebarBoardItem[] = []
      const seen = new Set<number>()
      if (cat.sub && Array.isArray(cat.sub)) {
        for (const sub of cat.sub) {
          if (sub.content && Array.isArray(sub.content)) {
            for (const board of sub.content) {
              if (!seen.has(board.fid)) {
                seen.add(board.fid)
                boards.push({ fid: board.fid, stid: board.stid, name: board.name })
              }
            }
          }
        }
      }
      const prev = prevCollapsed.get(cat.id)
      sections.push({
        id: cat.id, name: cat.name, items: boards,
        collapsed: prev !== undefined ? prev : true, collapsible: true, rev: this.catVersion
      })
    }
    this.sidebarDataSource.replaceAll(sections)
  }

  build() {
    if (this.currentBreakpoint === 'sm') {
      if (this.isLoading) {
        Stack({ alignContent: Alignment.TopEnd }) {
          Column() {
            LoadingProgress().width(24).height(24).color(AppColors.textTertiary)
          }
          .width('100%').height('100%')
          .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          this.NotificationCorner()
        }
        .width('100%').height('100%')
      } else if (!this.hasSections()) {
        Stack({ alignContent: Alignment.TopEnd }) {
          this.CategoryFallbackContent()
          this.NotificationCorner()
        }
        .width('100%').height('100%')
      } else {
        this.MobileTwoPanelContent()
      }
    } else {
      this.SidebarListContent()
    }
  }

  /**
   * 单列（sm）加载中 / 无板块兜底态的消息入口：固定在窗口右上角，与两栏右侧内容区
   * （RightFavContent / RightCategoryContent）头部铃铛的落点一致（right 12 / top
   * statusBarHeight + 4），保证 sm 任一状态下恰好一个可见入口。
   * sm 断点没有侧栏；md/lg 的唯一入口是 {@link SidebarNotificationHeader}，主题列表
   * 在 md/lg 不再重复渲染通知铃铛。
   */
  @Builder
  NotificationCorner() {
    Row() {
      NotificationButton()
    }
    .width(36).height(36)
    .justifyContent(FlexAlign.End)
    .margin({ top: this.statusBarHeight + 4, right: 12 })
  }

  private isFavBoard(fid: number): boolean {
    for (const f of this.favoritesList) {
      if (f.fid === fid) return true
    }
    return false
  }

  private handleToggleFav(fid: number, name: string): void {
    if (this.isFavBoard(fid)) {
      appStore.settingsStore.removeFavorite(fid)
    } else {
      const fb = new FavBoard()
      fb.fid = fid
      fb.stid = fid
      fb.name = name
      appStore.settingsStore.addFavorite(fb)
    }
  }

  @Builder
  SidebarListContent() {
    Column() {
      this.SidebarNotificationHeader()
      if (this.isLoading) {
        Column() {
          LoadingProgress().width(this.boardSize(24)).height(this.boardSize(24)).color(AppColors.textTertiary)
        }
        .width('100%').layoutWeight(1)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else if (!this.hasSections()) {
        Column() {
          this.CategoryFallbackContent()
        }
        .width('100%').layoutWeight(1)
      } else {
        List({ space: 0 }) {
          LazyForEach(this.sidebarDataSource, (section: SidebarSection) => {
            ListItemGroup({
              header: this.SidebarSectionHeader(section)
            }) {
              if (!section.collapsed) {
                ForEach(section.items, (item: SidebarBoardItem) => {
                  ListItem() {
                    Row() {
                      BoardIcon({ url: `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/${item.fid}.png`, iconSize: this.boardSize(section.collapsible ? 18 : 20), iconRadius: section.collapsible ? 4 : 5 })
                      Text(item.name)
                        .fontSize(this.textSize(12)).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ left: 6 }).layoutWeight(1)
                      if (section.collapsible) {
                        Text(this.isFavBoard(item.fid) ? '★' : '☆')
                          .fontSize(this.textSize(12))
                          .fontColor(this.isFavBoard(item.fid) ? AppColors.primary : AppColors.textTertiary)
                          .margin({ left: 4 })
                          .onClick(() => {
                            this.handleToggleFav(item.fid, item.name)
                          })
                      }
                    }
                    .width('100%').height(this.boardSize(section.collapsible ? 30 : 32))
                    .padding({ left: section.collapsible ? 22 : 8, right: 8 })
                    .alignItems(VerticalAlign.Center)
                    .borderRadius(8)
                    .backgroundColor(this.isActiveBoard(item.fid) ? AppColors.bgSecondary : Color.Transparent)
                    .onClick(() => {
                      routerStore.navigateForum(item.fid, item.name)
                    })
                  }
                }, (item: SidebarBoardItem) => `${item.fid}`)
              }
            }
          }, (section: SidebarSection) => `${section.id}_${section.collapsed}_${section.rev}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .cachedCount(2)
        .divider({ strokeWidth: 0.5, color: AppColors.separator })
      }
    }
    .width('100%').height('100%')
  }

  /**
   * 多列（md/lg）侧边栏顶部的固定消息入口：始终位于列表上方，不随收藏/分类分区切换、
   * 也不随加载中/空态显隐。放在 CommunityPanel 内，SidebarComponent 的搜索/AI 行与
   * 底部功能区保持原样。
   *
   * 这是 md/lg 下整个首页唯一的通知入口：MainPage 在这些断点始终显示侧边栏，而
   * TopicListPanel 在 md/lg 不再渲染自己的通知铃铛（仅 sm 无侧栏时保留版块入口）。
   */
  @Builder
  SidebarNotificationHeader() {
    Row() {
      NotificationButton()
    }
    .width('100%')
    .justifyContent(FlexAlign.End)
    .padding({ left: 8, right: 8, top: 4, bottom: 2 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  CategoryFallbackContent() {
    Column() {
      Text(this.loadError.length > 0 ? this.loadError : '暂无板块')
        .fontSize(this.textSize(14))
        .fontColor(AppColors.textTertiary)
        .textAlign(TextAlign.Center)
        .padding({ left: 16, right: 16 })
      Button('重试')
        .fontSize(this.textSize(13))
        .fontColor(AppColors.primary)
        .backgroundColor(Color.Transparent)
        .margin({ top: 12 })
        .onClick(() => {
          this.retryCategories()
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  SidebarSectionHeader(section: SidebarSection) {
    Row() {
      if (section.collapsible) {
        Text('›')
          .fontSize(this.textSize(14)).fontColor(AppColors.textTertiary).margin({ right: 6 })
          .rotate({ angle: section.collapsed ? 0 : 90 })
      }
      if (section.collapsible && section.id !== '__fav__') {
        Image(this.getCategoryIconUrl(section.id))
          .width(this.boardSize(18)).height(this.boardSize(18)).borderRadius(4).objectFit(ImageFit.Cover)
          .margin({ right: 6 })
          .onError(() => {})
      }
      Text(section.name)
        .fontSize(this.textSize(section.collapsible ? 13 : 11))
        .fontWeight(FontWeight.Bold)
        .fontColor(section.collapsible ? AppColors.textPrimary : AppColors.textSecondary)
      if (section.collapsible && this.currentBreakpoint !== 'lg') {
        Text(section.items.length.toString())
          .fontSize(this.textSize(11)).fontColor(AppColors.textTertiary).margin({ left: 6 })
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      if (section.collapsible) {
        this.toggleSidebarSection(section)
      }
    })
  }

  /**
   * 单列（sm）内容区的两栏形态：左侧 80vp 图标栏 + 右侧板块内容。
   *
   * 图标栏底部挂**与多列侧边栏同一份** {@link SidebarFooterComponent}（`showColumnRatio: false`，
   * 单列没有列占比可调，只保留设置入口）：设置入口在单列与多列下都落在侧边栏底部同一位置，
   * 用户换形态时不需要重新找。
   *
   * 为此图标栏由单层 `Scroll` 改为「`Scroll`（layoutWeight(1)）+ 底部功能区」的纵向结构 ——
   * 功能区必须**钉在底部**，跟着横幅/分类一起滚走就失去"固定入口"的意义了；图标栏自身的
   * 底色与右侧分隔线随之移到外层 `Column`，否则功能区那一截没有底色、分隔线也断在半空。
   */
  @Builder
  MobileTwoPanelContent() {
    Row() {
      Column() {
        Scroll() {
          Column() {
            Column() {
              Avatar({
                avatar: this.authState.avatarUrl,
                uid: this.authState.uid,
                name: this.authState.nickName,
                avatarSize: 36
              })
              Text(this.authState.nickName || '未登录')
                .fontSize(this.textSize(13)).fontWeight(FontWeight.Bold)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 8 })
            }
            .width('100%')
            .padding({ top: 14 + this.statusBarHeight, bottom: 14 })
            .alignItems(HorizontalAlign.Center)
            .onClick(() => {
              if (this.authState.uid) {
                routerStore.navigateActivity(Screen.profile(this.authState.uid))
              }
            })

            Row() {
              Image($r('app.media.icon_search')).width(14).height(14).fillColor(AppColors.textTertiary).margin({ right: 6 })
              Text('搜索').fontSize(this.textSize(12)).fontColor(AppColors.textTertiary)
            }
            .width('100%').height(28).padding({ left: 10, right: 10 })
            .backgroundColor(AppColors.bgSecondary).borderRadius(8)
            .margin({ left: 12, right: 12, top: 6, bottom: 6 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              routerStore.navigateSearch()
            })

            Row() {
              Image($r('app.media.icon_ai')).width(14).height(14).fillColor(AppColors.primary)
            }
            .width('100%').height(28)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(AppColors.bgSecondary).borderRadius(8)
            .margin({ left: 12, right: 12, bottom: 6 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.getUIContext().getRouter().pushUrl({
                url: 'pages/ai/AiChatPage',
                params: { title: 'AI 助手' }
              })
            })

            Divider().width('100%').color(AppColors.separator).margin({ top: 4, bottom: 4 })

            if (this.favoritesList.length > 0) {
              this.SidebarTabItem('__fav__', '收藏板块')
            }
            ForEach(this.categories, (cat: Category) => {
              this.SidebarTabItem(cat.id, cat.name)
            }, (cat: Category) => cat.id)
          }
          .width('100%')
          .constraintSize({ minHeight: '100%' })
          .padding({ bottom: 6 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)

        SidebarFooterComponent({ showColumnRatio: false })
      }
      .width(80).height('100%')
      .backgroundColor(AppColors.bgTertiary)
      .border({ width: { right: 0.5 }, color: AppColors.separator })

      if (this.selectedSectionId === '__fav__') {
        this.RightFavContent()
      } else {
        this.RightCategoryContent()
      }
    }
    .width('100%').height('100%')
  }

  @Builder
  SidebarTabItem(id: string, name: string) {
    Column() {
      if (id === '__fav__') {
        Image($r('app.media.icon_star'))
          .width(this.boardSize(26)).height(this.boardSize(26))
          .fillColor(this.selectedSectionId === id ? AppColors.primary : AppColors.textSecondary)
      } else {
        Image(this.getCategoryIconUrl(id))
          .width(this.boardSize(26)).height(this.boardSize(26)).borderRadius(6).objectFit(ImageFit.Cover)
          .onError(() => {})
      }
      Text(name)
        .fontSize(this.textSize(12))
        .fontColor(this.selectedSectionId === id ? AppColors.primary : AppColors.textSecondary)
        .fontWeight(this.selectedSectionId === id ? FontWeight.Bold : FontWeight.Regular)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 4 })
    }
    .width('100%').constraintSize({ minHeight: this.boardSize(60) })
    .padding({ left: 2, right: 2, top: 8, bottom: 4 })
    .backgroundColor(this.selectedSectionId === id ? AppColors.bgSecondary : Color.Transparent)
    .borderRadius(8).margin({ top: 2 })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.selectedSectionId = id
    })
  }

  @Builder
  RightFavContent() {
    Column() {
      if (this.favoritesList.length > 0) {
        Row() {
          Text('收藏板块')
            .fontSize(this.textSize(15)).fontWeight(FontWeight.Bold).fontColor(AppColors.primary)
            .layoutWeight(1)
          NotificationButton()
        }
        .width('100%').padding({ left: 12, right: 12, top: this.statusBarHeight + 4, bottom: 4 })
        .alignItems(VerticalAlign.Center)

        List() {
          ForEach(this.favoritesList, (fav: FavBoard) => {
            ListItem() {
              Row() {
                BoardIcon({ url: `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/${fav.fid}.png`, iconSize: this.boardSize(36), iconRadius: 8 })
                Text(fav.name)
                  .fontSize(this.textSize(14)).fontColor(AppColors.textPrimary).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ left: 10 }).layoutWeight(1)
                Text('★')
                  .fontSize(this.textSize(16)).fontColor(AppColors.primary)
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.handleToggleFav(fav.fid, fav.name)
                  })
              }
              .width('100%').height(this.boardSize(52)).padding({ left: 12, right: 12 })
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                routerStore.navigateForum(fav.fid, fav.name)
              })
            }
          }, (fav: FavBoard) => fav.fid.toString())
        }
        .width('100%').layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: AppColors.separator })
        .scrollBar(BarState.Off)
      }
    }
    .layoutWeight(1).height('100%')
  }

  @Builder
  RightCategoryContent() {
    Column() {
      ForEach(this.categories, (cat: Category) => {
        if (cat.id === this.selectedSectionId) {
          Row() {
            Image(this.getCategoryIconUrl(cat.id))
              .width(this.boardSize(18)).height(this.boardSize(18)).borderRadius(4).objectFit(ImageFit.Cover)
              .margin({ right: 8 })
              .onError(() => {})
            Text(cat.name)
              .fontSize(this.textSize(15)).fontWeight(FontWeight.Bold).fontColor(AppColors.textPrimary)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            NotificationButton()
          }
          .width('100%').padding({ left: 12, right: 12, top: this.statusBarHeight + 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)

          if (this.collectBoardsFromCat(cat).length > 0) {
            List() {
              ForEach(this.collectBoardsFromCat(cat), (board: BoardContent) => {
                ListItem() {
                  Row() {
                    BoardIcon({ url: `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/${board.fid}.png`, iconSize: this.boardSize(36), iconRadius: 8 })
                    Column() {
                      Text(board.name)
                        .fontSize(this.textSize(14)).fontColor(AppColors.textPrimary).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (board.info.length > 0) {
                        Text(board.info)
                          .fontSize(this.textSize(11)).fontColor(AppColors.textTertiary).maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .margin({ top: 2 })
                      }
                    }
                    .margin({ left: 10 }).layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    .justifyContent(FlexAlign.Center)
                    Text(this.isFavBoard(board.fid) ? '★' : '☆')
                      .fontSize(this.textSize(16))
                      .fontColor(this.isFavBoard(board.fid) ? AppColors.primary : AppColors.textTertiary)
                      .margin({ left: 8 })
                      .onClick(() => {
                        this.handleToggleFav(board.fid, board.name)
                      })
                  }
                  .width('100%').height(this.boardSize(60)).padding({ left: 12, right: 12 })
                  .alignItems(VerticalAlign.Center)
                  .onClick(() => {
                    routerStore.navigateForum(board.fid, board.name)
                  })
                }
              }, (board: BoardContent) => board.fid.toString())
            }
            .width('100%').layoutWeight(1)
            .divider({ strokeWidth: 0.5, color: AppColors.separator })
            .scrollBar(BarState.Off)
          } else {
            Text('暂无板块')
              .fontSize(this.textSize(14)).fontColor(AppColors.textTertiary).margin({ top: this.statusBarHeight + 40 })
              .width('100%').textAlign(TextAlign.Center)
          }
        }
      }, (cat: Category) => cat.id)
    }
    .layoutWeight(1).height('100%')
  }

  @Builder
  FavoritesGrid() {
    Column() {
      Row() {
        Text('我的收藏')
          .fontSize(this.textSize(13)).fontWeight(FontWeight.Bold).fontColor(AppColors.primary)
        Text(`${this.favoritesList.length} 个板块`)
          .fontSize(this.textSize(11)).fontColor(AppColors.textTertiary)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 6 })
      .justifyContent(FlexAlign.SpaceBetween)

      GridRow({ columns: { sm: 4, md: 4, lg: 3 }, gutter: 8 }) {
        ForEach(this.favoritesList, (fav: FavBoard) => {
          GridCol() {
            Column() {
              Stack() {
                BoardIcon({ url: `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/${fav.fid}.png`, iconSize: this.boardSize(44), iconRadius: 12 })
              }
              .width(this.boardSize(44)).height(this.boardSize(44)).borderRadius(12).backgroundColor(AppColors.bgSecondary)

              Text(fav.name)
                .fontSize(this.textSize(11)).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: this.boardSize(56) })
            }
            .padding({ top: 8, bottom: 8 }).alignItems(HorizontalAlign.Center)
            .onClick(() => {
              routerStore.navigateForum(fav.fid, fav.name)
            })
          }
        })
      }
      .width('100%').padding({ left: 8, right: 8, bottom: 14 })
    }
    .width('92%').backgroundColor(AppColors.bgTertiary).borderRadius(12).margin({ bottom: 8 })
  }

  @Builder
  CategoryGrid(cat: Category) {
    Column() {
      Row() {
        Image(this.getCategoryIconUrl(cat.id))
          .width(this.boardSize(16)).height(this.boardSize(16)).borderRadius(4).objectFit(ImageFit.Cover)
          .margin({ right: 6 })
          .onError(() => {})
        Text(cat.name).fontSize(this.textSize(13)).fontWeight(FontWeight.Bold)
        Text(this.collectBoardCountForCat(cat).toString())
          .fontSize(this.textSize(11)).fontColor(AppColors.textTertiary).margin({ left: 6 })
      }
      .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 8 })
      .alignItems(VerticalAlign.Center)

      GridRow({ columns: { sm: 4, md: 4, lg: 3 }, gutter: 8 }) {
        ForEach(this.collectBoardsFromCat(cat), (board: BoardContent) => {
          GridCol() {
            Column() {
              Stack() {
                BoardIcon({ url: `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/${board.fid}.png`, iconSize: this.boardSize(40), iconRadius: 10 })
              }
              .width(this.boardSize(40)).height(this.boardSize(40)).borderRadius(10).backgroundColor(AppColors.bgSecondary)

              Text(board.name)
                .fontSize(this.textSize(11)).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: this.boardSize(52) })
                .fontColor(AppColors.textPrimary)
            }
            .padding({ top: 10, bottom: 10 }).alignItems(HorizontalAlign.Center)
            .onClick(() => {
              routerStore.navigateForum(board.fid, board.name)
            })
          }
        })
      }
      .width('100%').padding({ left: 6, right: 6 })
      .backgroundColor(AppColors.bgTertiary).borderRadius(12)
    }
    .width('92%')
  }

  private getCategoryIconUrl(catId: string): string {
    return `${NGA_IMG4_BASE}/ngabbs/nga_classic/f/app/c/${catId}.android_xh.png`
  }

  private isActiveBoard(fid: number): boolean {
    return this.router.boardSlot !== null && this.router.boardSlot.fid === fid
  }

  private collectBoardsFromCat(cat: Category): BoardContent[] {
    const seen = new Set<number>()
    const boards: BoardContent[] = []
    if (cat.sub && Array.isArray(cat.sub)) {
      for (const sub of cat.sub) {
        if (sub.content && Array.isArray(sub.content)) {
          for (const board of sub.content) {
            if (!seen.has(board.fid)) {
              seen.add(board.fid)
              boards.push(board)
            }
          }
        }
      }
    }
    return boards
  }

  private collectBoardCountForCat(cat: Category): number {
    return this.collectBoardsFromCat(cat).length
  }

  private toggleSidebarSection(section: SidebarSection): void {
    const idx = this.sidebarDataSource.indexOf(section.id)
    if (idx < 0) {
      return
    }
    const updated: SidebarSection = {
      id: section.id,
      name: section.name,
      items: section.items,
      collapsed: !section.collapsed,
      collapsible: section.collapsible,
      rev: section.rev
    }
    this.sidebarDataSource.updateSection(idx, updated)
  }
}
