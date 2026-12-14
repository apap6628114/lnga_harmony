import { describe, expect, it } from '@ohos/hypium'
import {
  dismissContentSelections,
  dismissTextSelectionForScrollSource,
  dismissTextSelections,
  hasActiveTextSelection,
  registerTextSelectionSession,
  shouldDismissTextSelectionOnScroll,
  unregisterTextSelectionSession,
} from '../main/ets/common/components/bbcode/BBCodeSelectionSession'
import {
  dismissAnalyzerSessions,
  registerAnalyzerSession,
} from '../main/ets/common/media/ImageAnalyzerSession'

/**
 * 选区清理回调探针：只记录被调用次数，不依赖任何 ArkUI 状态。
 */
class SelectionDismissProbe {
  /** 清理回调被调用的次数。 */
  calls: number = 0

  /**
   * 构造清理回调。
   *
   * @returns 每次被调用即自增计数的回调
   */
  handler(): () => void {
    return (): void => {
      this.calls += 1
    }
  }
}

/**
 * 注册正文文本选区会话登记表的回归测试。
 *
 * 保护的是"跨节点选区清理"链路里可单测的纯逻辑：登记 / 注销 / 活跃判断 / 一次性拆除全部，
 * 以及拆除回调内注销自己、回调内新登记会话等真实时序；同时验证文本选区与图片识图选区
 * 各自隔离、组合入口能同时收干净。UI 选区本身由系统 `SelectionContainer` 持有，不在单测范围。
 */
export default function bbCodeSelectionSessionUnitTest(): void {
  describe('bbCodeSelectionSession', (): void => {
    it('dismissesRegisteredSessionExactlyOnce', 0, (): void => {
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      dismissTextSelections()

      expect(probe.calls).assertEqual(1)
      /* 会话已被收走，再次拆除不应重复回调（宿主列表每帧都会调一次）。 */
      dismissTextSelections()
      expect(probe.calls).assertEqual(1)
    })

    it('skipsUnregisteredSession', 0, (): void => {
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      const token: number = registerTextSelectionSession(probe.handler())

      unregisterTextSelectionSession(token)
      dismissTextSelections()

      expect(probe.calls).assertEqual(0)
    })

    it('tracksActiveStateAcrossRegisterAndDismiss', 0, (): void => {
      dismissContentSelections()
      expect(hasActiveTextSelection()).assertFalse()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      expect(hasActiveTextSelection()).assertTrue()
      dismissTextSelections()
      expect(hasActiveTextSelection()).assertFalse()
    })

    it('ignoresUnknownAndRepeatedToken', 0, (): void => {
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      const token: number = registerTextSelectionSession(probe.handler())

      /* 组件销毁路径可能重复调用注销（含 0 号无效句柄），不能误伤别的会话。 */
      unregisterTextSelectionSession(0)
      unregisterTextSelectionSession(token)
      unregisterTextSelectionSession(token)
      dismissTextSelections()

      expect(probe.calls).assertEqual(0)
    })

    it('dismissesEveryLiveSession', 0, (): void => {
      dismissContentSelections()
      const first: SelectionDismissProbe = new SelectionDismissProbe()
      const second: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(first.handler())
      registerTextSelectionSession(second.handler())

      dismissTextSelections()

      expect(first.calls).assertEqual(1)
      expect(second.calls).assertEqual(1)
    })

    it('unregistersOnlyMatchingToken', 0, (): void => {
      dismissContentSelections()
      const first: SelectionDismissProbe = new SelectionDismissProbe()
      const second: SelectionDismissProbe = new SelectionDismissProbe()
      const firstToken: number = registerTextSelectionSession(first.handler())
      const secondToken: number = registerTextSelectionSession(second.handler())

      /* 句柄必须唯一：否则"注销自己那条"会误删别人的会话。 */
      expect(firstToken === secondToken).assertFalse()
      unregisterTextSelectionSession(firstToken)
      dismissTextSelections()

      expect(first.calls).assertEqual(0)
      expect(second.calls).assertEqual(1)
    })

    it('keepsOnlyLatestSessionOfSameOwner', 0, (): void => {
      /* 同一正文组件二次建立选区：先注销旧句柄再登记新句柄，一次拆除只应回调最新的那个。 */
      dismissContentSelections()
      const stale: SelectionDismissProbe = new SelectionDismissProbe()
      const latest: SelectionDismissProbe = new SelectionDismissProbe()
      unregisterTextSelectionSession(registerTextSelectionSession(stale.handler()))
      registerTextSelectionSession(latest.handler())

      dismissTextSelections()

      expect(stale.calls).assertEqual(0)
      expect(latest.calls).assertEqual(1)
    })

    it('toleratesUnregisterInsideDismissCallback', 0, (): void => {
      dismissContentSelections()
      const order: number[] = []
      let ownToken: number = 0
      ownToken = registerTextSelectionSession((): void => {
        order.push(1)
        unregisterTextSelectionSession(ownToken)
      })
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      dismissTextSelections()

      expect(order.length).assertEqual(1)
      expect(order[0]).assertEqual(1)
      expect(probe.calls).assertEqual(1)
      /* 回调内注销的句柄不会破坏本次拆除，后续拆除也不残留。 */
      dismissTextSelections()
      expect(order.length).assertEqual(1)
      expect(probe.calls).assertEqual(1)
    })

    it('keepsSessionRegisteredDuringDismissCallback', 0, (): void => {
      dismissContentSelections()
      const late: SelectionDismissProbe = new SelectionDismissProbe()
      let reentered: boolean = false
      registerTextSelectionSession((): void => {
        if (!reentered) {
          reentered = true
          registerTextSelectionSession(late.handler())
        }
      })

      dismissTextSelections()

      /* 登记表在回调之前换表：回调里新登记的会话属于"下一次交互"，不被本次拆除吞掉。 */
      expect(reentered).assertTrue()
      expect(late.calls).assertEqual(0)

      dismissTextSelections()
      expect(late.calls).assertEqual(1)
    })

    it('dismissesTextAndAnalyzerTogether', 0, (): void => {
      dismissContentSelections()
      const textProbe: SelectionDismissProbe = new SelectionDismissProbe()
      const analyzerProbe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(textProbe.handler())
      registerAnalyzerSession(analyzerProbe.handler())

      dismissContentSelections()

      expect(textProbe.calls).assertEqual(1)
      expect(analyzerProbe.calls).assertEqual(1)
      expect(hasActiveTextSelection()).assertFalse()
      /* 幂等：宿主滚动逐帧调用不能重复触发清理。 */
      dismissContentSelections()
      expect(textProbe.calls).assertEqual(1)
      expect(analyzerProbe.calls).assertEqual(1)
    })

    it('keepsAnalyzerSessionWhenOnlyTextDismissed', 0, (): void => {
      dismissContentSelections()
      const textProbe: SelectionDismissProbe = new SelectionDismissProbe()
      const analyzerProbe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(textProbe.handler())
      registerAnalyzerSession(analyzerProbe.handler())

      dismissTextSelections()

      /* 文本入口不能误伤图片识图选区；两者由各自入口与组合入口分别管理。 */
      expect(textProbe.calls).assertEqual(1)
      expect(analyzerProbe.calls).assertEqual(0)

      dismissAnalyzerSessions()
      expect(analyzerProbe.calls).assertEqual(1)
    })

    it('keepsTextSelectionDuringAutoScroll', 0, (): void => {
      /* 选区手柄拖到边缘触发的自动滚动是 OTHER_USER_INPUT；清选区会直接打断跨屏选择。
         该来源同时包含鼠标滚轮/键盘输入，因此外部键鼠滚动也不清选区（已知限制，见指南 §4）。 */
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      expect(shouldDismissTextSelectionOnScroll(ScrollSource.OTHER_USER_INPUT)).assertFalse()
      dismissTextSelectionForScrollSource(ScrollSource.OTHER_USER_INPUT)

      expect(probe.calls).assertEqual(0)
      expect(hasActiveTextSelection()).assertTrue()
      /* 用例结束复位全局登记表，避免影响后续套件。 */
      dismissContentSelections()
    })

    it('dismissesTextSelectionForManualScroll', 0, (): void => {
      /* 手动拖拽、惯性滚动、滚动条拖动仍按"滚动清选区"处理。 */
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      expect(shouldDismissTextSelectionOnScroll(ScrollSource.DRAG)).assertTrue()
      dismissTextSelectionForScrollSource(ScrollSource.DRAG)

      expect(probe.calls).assertEqual(1)
      expect(hasActiveTextSelection()).assertFalse()
    })

    it('dismissesTextSelectionForFlingAndScrollBar', 0, (): void => {
      /* 惯性滚动与滚动条拖动同属手动滚动；策略函数必须覆盖，否则会漏清。 */
      dismissContentSelections()
      const flingProbe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(flingProbe.handler())
      expect(shouldDismissTextSelectionOnScroll(ScrollSource.FLING)).assertTrue()
      dismissTextSelectionForScrollSource(ScrollSource.FLING)
      expect(flingProbe.calls).assertEqual(1)

      const barProbe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(barProbe.handler())
      expect(shouldDismissTextSelectionOnScroll(ScrollSource.SCROLL_BAR)).assertTrue()
      expect(shouldDismissTextSelectionOnScroll(ScrollSource.SCROLL_BAR_FLING)).assertTrue()
      dismissTextSelectionForScrollSource(ScrollSource.SCROLL_BAR)
      expect(barProbe.calls).assertEqual(1)

      const barFlingProbe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(barFlingProbe.handler())
      dismissTextSelectionForScrollSource(ScrollSource.SCROLL_BAR_FLING)
      expect(barFlingProbe.calls).assertEqual(1)
      expect(hasActiveTextSelection()).assertFalse()
    })

    it('keepsTextSelectionForProgrammaticScroll', 0, (): void => {
      /* 程序化滚动/回弹/其他输入不在这里打断选区；选区由离页、动作等入口负责收口。 */
      dismissContentSelections()
      const probe: SelectionDismissProbe = new SelectionDismissProbe()
      registerTextSelectionSession(probe.handler())

      expect(shouldDismissTextSelectionOnScroll(ScrollSource.SCROLLER)).assertFalse()
      expect(shouldDismissTextSelectionOnScroll(ScrollSource.SCROLLER_ANIMATION)).assertFalse()
      expect(shouldDismissTextSelectionOnScroll(ScrollSource.EDGE_EFFECT)).assertFalse()
      dismissTextSelectionForScrollSource(ScrollSource.SCROLLER)
      dismissTextSelectionForScrollSource(ScrollSource.SCROLLER_ANIMATION)
      dismissTextSelectionForScrollSource(ScrollSource.EDGE_EFFECT)

      expect(probe.calls).assertEqual(0)
      expect(hasActiveTextSelection()).assertTrue()
      /* 用例结束复位全局登记表，避免影响后续套件。 */
      dismissContentSelections()
    })
  })
}
