import { AppColors } from '../constants/Constants'

const PULL_LIMIT: number = 80

/** 方向锁定的最小位移（vp）：与 PanGesture distance 分开，手指移动达到该值后锁定单一方向。 */
const DIRECTION_LOCK_DISTANCE: number = 10

/** 横向滑动判定比例：|dx| 至少为 |dy| 的该倍数才视为横向，否则归入纵向。 */
const HORIZONTAL_SWIPE_RATIO: number = 1.4

/**
 * 判断一次拖动是否应按横向滑动/翻页处理。
 *
 * 手势方向锁定（`ReadingGesture`）与滑页位移更新（`ThreadPanel.updateSlide`）必须共用
 * 这一个比例：两者阈值不一致时，斜向滑动会同时被纵向锁定排除、又被翻页阈值拒绝，
 * 表现为两个方向都不响应。
 *
 * @param dx - 横向位移
 * @param dy - 纵向位移
 * @returns 是否按横向处理
 */
export function isHorizontalSwipeDrag(dx: number, dy: number): boolean {
  return Math.abs(dx) >= Math.abs(dy) * HORIZONTAL_SWIPE_RATIO
}

/** 仅在按下时采样边界。方向锁定后，不把惯性滚动、横拖或多指操作当成刷新。 */
export class ReadingGesture {
  private x: number = 0
  private y: number = 0
  private last: number = 0
  private travel: number = 0
  private top: boolean = false
  private bottom: boolean = false
  private generation: number = -1
  private active: boolean = false
  vertical: boolean = false
  horizontal: boolean = false
  cancelled: boolean = false
  pull: number = 0

  touch(event: TouchEvent, generation: number, top: boolean, bottom: boolean,
    hide: (hidden: boolean) => void): number {
    const p = event.changedTouches[0]
    if (!p || event.type === TouchType.Cancel || event.touches.length > 1) {
      this.active = false
      this.cancelled = true
      this.pull = 0
      return 0
    }
    if (event.type === TouchType.Down) {
      this.active = true
      this.cancelled = false
      this.vertical = false
      this.horizontal = false
      this.generation = generation
      this.x = p.windowX
      this.y = p.windowY
      this.last = this.y
      this.travel = 0
      this.top = top
      this.bottom = bottom
      this.pull = 0
      return 0
    }
    if (!this.active || generation !== this.generation) {
      this.pull = 0
      return 0
    }
    const dx = p.windowX - this.x
    const dy = p.windowY - this.y
    if (!this.vertical && !this.horizontal && Math.max(Math.abs(dx), Math.abs(dy)) >= DIRECTION_LOCK_DISTANCE) {
      this.horizontal = isHorizontalSwipeDrag(dx, dy)
      this.vertical = !this.horizontal
      this.top = this.top && dy > 0
      this.bottom = this.bottom && dy < 0
    }
    if (this.vertical) {
      const delta = p.windowY - this.last
      this.last = p.windowY
      if (delta * this.travel < 0) this.travel = 0
      this.travel += delta
      if (Math.abs(this.travel) > 18) {
        hide(this.travel < 0)
        this.travel = 0
      }
      /*
       * 方向锁（isHorizontalSwipeDrag）已保证 vertical 分支只会出现在纵向拖动：这里不再叠加
       * 1.3 倍轴向阈值，否则斜向 1.0–1.4 区间会锁纵向但 pull 恒为 0（方向锁与下拉进度不一致）。
       */
      this.pull = (this.top ? Math.max(0, dy) : this.bottom ? Math.min(0, dy) : 0) / PULL_LIMIT
    }
    if (event.type !== TouchType.Up) return 0
    this.active = false
    const action = Math.abs(this.pull) >= 1 ? Math.sign(this.pull) : 0
    this.pull = 0
    return action
  }
}

/** 短尾页无法顶对齐时，仅补足被截断的滚动距离。用户开始操作后停止校正。 */
export function alignReadingAnchor(scroller: Scroller, index: number, inset: number,
  valid: () => boolean, pad: (gap: number) => void): void {
  scroller.scrollToIndex(index, false, ScrollAlign.START)
  setTimeout((): void => {
    if (!valid()) return
    let gap = 0
    try {
      gap = Math.ceil(scroller.getItemRect(index).y - inset)
    } catch (error) {
      return
    }
    if (gap < 1) return
    pad(gap)
    setTimeout((): void => {
      if (valid()) scroller.scrollToIndex(index, false, ScrollAlign.START)
    }, 20)
  }, 24)
}

@Component
export struct PullHint {
  @Prop progress: number = 0
  @Prop busy: number = 0
  @Prop topInset: number = 0
  @Prop bottomInset: number = 0

  build() {
    Stack({ alignContent: this.busy + this.progress < 0 ? Alignment.Bottom : Alignment.Top }) {
      if (this.busy || this.progress) {
        Row({ space: 8 }) {
          if (this.busy) {
            LoadingProgress().height(18).width(18)
          } else {
            Image($r('app.media.icon_refresh')).width(16).height(16).fillColor(AppColors.textPrimary)
              .rotate({ angle: this.progress * 180 })
          }
          Text(this.busy ? '正在刷新' : Math.abs(this.progress) >= 1 ? '松开刷新' :
            this.progress > 0 ? '下拉刷新' : '上拉刷新').fontSize(13).fontColor(AppColors.textPrimary)
        }
        .padding({ left: 14, right: 14, top: 9, bottom: 9 }).borderRadius(22)
        .backgroundColor(AppColors.bg).shadow({ radius: 10, color: '#26000000' })
        .opacity(this.busy ? 1 : Math.min(1, Math.abs(this.progress) * 1.6))
        .translate({ y: this.busy ? 0 : Math.sign(this.progress) * (Math.min(1.35, Math.abs(this.progress)) - 1) * 36 })
      }
    }
    .width('100%').height('100%').padding({ top: this.topInset + 10, bottom: this.bottomInset + 20 })
    .hitTestBehavior(HitTestMode.None)
  }
}
