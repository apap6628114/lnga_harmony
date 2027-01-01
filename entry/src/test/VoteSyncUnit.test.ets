import { describe, it, expect } from '@ohos/hypium'
import { VoteInfo, VoteOption } from '../main/ets/model/Vote'
import {
  clearAllVoteSnapshots,
  cloneVoteInfo,
  PollVoteSnapshot,
  publishPollSnapshot,
  publishVoteSnapshot,
  reconcilePollSnapshot,
  reconcileVoteSnapshot,
  readPollSnapshot,
  readVoteSnapshot,
  VoteSnapshot
} from '../main/ets/common/utils/VoteSync'

/**
 * 注册投票状态跨实例同步快照层的单元测试。
 */
export default function voteSyncUnitTest(): void {
  describe('voteSyncSnapshots', (): void => {
    it('isolatesVoteSnapshotsByScopeAndPid', 0, (): void => {
      /**
       * 点赞/点踩快照按账号 + pid 隔离：不同账号、不同楼层互不影响。
       */
      clearAllVoteSnapshots()
      publishVoteSnapshot('u1', 10, true, false, 1, 0)
      publishVoteSnapshot('u2', 10, false, true, 0, 1)
      publishVoteSnapshot('u1', 11, false, true, 0, 2)

      const u1p10: VoteSnapshot | undefined = readVoteSnapshot('u1', 10)
      const u2p10: VoteSnapshot | undefined = readVoteSnapshot('u2', 10)
      const u1p11: VoteSnapshot | undefined = readVoteSnapshot('u1', 11)
      expect(u1p10 !== undefined).assertTrue()
      expect(u2p10 !== undefined).assertTrue()
      expect(u1p11 !== undefined).assertTrue()
      if (u1p10 !== undefined) {
        expect(u1p10.score).assertEqual(1)
        expect(u1p10.votedUp).assertTrue()
        expect(u1p10.votedDown).assertFalse()
      }
      if (u2p10 !== undefined) {
        expect(u2p10.score).assertEqual(0)
        expect(u2p10.score2).assertEqual(1)
        expect(u2p10.votedUp).assertFalse()
        expect(u2p10.votedDown).assertTrue()
      }
      if (u1p11 !== undefined) {
        expect(u1p11.score2).assertEqual(2)
      }
    })

    it('advancesSerialOnEveryVotePublish', 0, (): void => {
      /** 每次发布都递增序号，供组件只应用比本地更新的快照。 */
      clearAllVoteSnapshots()
      const first: VoteSnapshot = publishVoteSnapshot('u1', 10, true, false, 1, 0)
      const second: VoteSnapshot = publishVoteSnapshot('u1', 10, false, true, 0, 1)

      expect(second.serial > first.serial).assertTrue()
      const latest: VoteSnapshot | undefined = readVoteSnapshot('u1', 10)
      expect(latest !== undefined).assertTrue()
      if (latest !== undefined) {
        expect(latest.serial).assertEqual(second.serial)
        expect(latest.votedUp).assertFalse()
        expect(latest.votedDown).assertTrue()
        expect(latest.score).assertEqual(0)
        expect(latest.score2).assertEqual(1)
      }
    })

    it('clearsVoteSnapshotsOnSessionReset', 0, (): void => {
      /** 打开/切换帖子清空快照，避免沿用上一会话的乐观分数。 */
      clearAllVoteSnapshots()
      publishVoteSnapshot('u1', 10, true, false, 1, 0)
      clearAllVoteSnapshots()

      expect(readVoteSnapshot('u1', 10) === undefined).assertTrue()
    })
  })

  describe('pollSyncSnapshots', (): void => {
    it('clonesVoteInfoWhenPublishing', 0, (): void => {
      /** 发布快照时深拷贝投票数据，源对象后续变化不得污染快照。 */
      clearAllVoteSnapshots()
      const source: VoteInfo = new VoteInfo()
      source.type = 0
      source.voteSum = 3
      source.userSum = 2
      const option: VoteOption = new VoteOption()
      option.id = '1'
      option.title = '选项一'
      option.voteNum = 2
      option.scoNum = 1
      source.options = [option]

      publishPollSnapshot('u1', 42, source, true)
      source.voteSum = 99
      option.voteNum = 88

      const snapshot: PollVoteSnapshot | undefined = readPollSnapshot('u1', 42)
      expect(snapshot !== undefined).assertTrue()
      if (snapshot !== undefined) {
        expect(snapshot.submitted).assertTrue()
        expect(snapshot.voteData.voteSum).assertEqual(3)
        expect(snapshot.voteData.userSum).assertEqual(2)
        expect(snapshot.voteData.options.length).assertEqual(1)
        expect(snapshot.voteData.options[0].voteNum).assertEqual(2)
        expect(snapshot.voteData.options[0].scoNum).assertEqual(1)
      }
    })

    it('appliesIndependentCloneToConsumers', 0, (): void => {
      /** 消费方拿到的应是独立拷贝，修改展示数据不会反向改写快照。 */
      clearAllVoteSnapshots()
      const source: VoteInfo = new VoteInfo()
      source.voteSum = 5
      publishPollSnapshot('u1', 42, source, true)
      const snapshot: PollVoteSnapshot | undefined = readPollSnapshot('u1', 42)
      expect(snapshot !== undefined).assertTrue()
      if (snapshot !== undefined) {
        const local: VoteInfo = cloneVoteInfo(snapshot.voteData)
        local.voteSum = 100
        expect(snapshot.voteData.voteSum).assertEqual(5)
        expect(local.voteSum).assertEqual(100)
      }
    })

    it('isolatesPollSnapshotsByScopeAndTid', 0, (): void => {
      /** 投票帖快照按账号 + 主题隔离。 */
      clearAllVoteSnapshots()
      const source: VoteInfo = new VoteInfo()
      source.voteSum = 1
      publishPollSnapshot('u1', 42, source, true)

      expect(readPollSnapshot('u1', 42) !== undefined).assertTrue()
      expect(readPollSnapshot('u2', 42) === undefined).assertTrue()
      expect(readPollSnapshot('u1', 43) === undefined).assertTrue()
      clearAllVoteSnapshots()
      expect(readPollSnapshot('u1', 42) === undefined).assertTrue()
    })
  })

  describe('voteSyncRefreshReconcile', (): void => {
    it('reconcilesExistingVoteSnapshotWithServerScoreAndPageFlags', 0, (): void => {
      /** 刷新合并后：已有快照按服务端分数 + 页面当前投票集合更新，并推进序号触发同步。 */
      clearAllVoteSnapshots()
      const first: VoteSnapshot = publishVoteSnapshot('u1', 10, true, false, 1, 0)
      const reconciled: VoteSnapshot | undefined = reconcileVoteSnapshot('u1', 10, 5, 1, true, false)
      expect(reconciled !== undefined).assertTrue()
      if (reconciled !== undefined) {
        expect(reconciled.score).assertEqual(5)
        expect(reconciled.score2).assertEqual(1)
        expect(reconciled.votedUp).assertTrue()
        expect(reconciled.votedDown).assertFalse()
        expect(reconciled.serial > first.serial).assertTrue()
        const latest: VoteSnapshot | undefined = readVoteSnapshot('u1', 10)
        expect(latest !== undefined).assertTrue()
        if (latest !== undefined) {
          expect(latest.score).assertEqual(5)
          expect(latest.score2).assertEqual(1)
          expect(latest.serial).assertEqual(reconciled.serial)
        }
      }
    })

    it('doesNotCreateVoteSnapshotWhenAbsent', 0, (): void => {
      /** 对账只更新已有快照：未投过票的 pid 不创建快照，其他账号/楼层不受影响。 */
      clearAllVoteSnapshots()
      publishVoteSnapshot('u1', 10, true, false, 1, 0)
      const missing: VoteSnapshot | undefined = reconcileVoteSnapshot('u1', 11, 9, 2, true, false)
      expect(missing === undefined).assertTrue()
      expect(reconcileVoteSnapshot('u2', 10, 9, 2, true, false) === undefined).assertTrue()
      expect(readVoteSnapshot('u1', 11) === undefined).assertTrue()
      expect(readVoteSnapshot('u2', 10) === undefined).assertTrue()
      const u1p10: VoteSnapshot | undefined = readVoteSnapshot('u1', 10)
      expect(u1p10 !== undefined).assertTrue()
      if (u1p10 !== undefined) {
        expect(u1p10.score).assertEqual(1)
      }
    })

    it('staysConsistentAcrossVoteRefreshCancelAndReVote', 0, (): void => {
      /** 投票 → 刷新拿到他人追加后的服务端分数 → 取消 → 再刷新 → 再投，全程以刷新后的分数为基准。 */
      clearAllVoteSnapshots()
      // 1. 点赞成功：乐观分数 1
      publishVoteSnapshot('u1', 10, true, false, 1, 0)
      // 2. 刷新：服务端分数已变 5（期间他人也点赞），页面投票集合仍为已赞
      const afterRefresh: VoteSnapshot | undefined = reconcileVoteSnapshot('u1', 10, 5, 0, true, false)
      expect(afterRefresh !== undefined).assertTrue()
      if (afterRefresh !== undefined) {
        expect(afterRefresh.score).assertEqual(5)
        expect(afterRefresh.votedUp).assertTrue()
        expect(afterRefresh.votedDown).assertFalse()
      }
      // 3. 取消点赞：应以刷新后的 5 为基准减 1 = 4
      const cancelScore: number = 5 + (0 - 1)
      publishVoteSnapshot('u1', 10, false, false, cancelScore, 0)
      let latest: VoteSnapshot | undefined = readVoteSnapshot('u1', 10)
      expect(latest !== undefined).assertTrue()
      if (latest !== undefined) {
        expect(latest.score).assertEqual(4)
        expect(latest.votedUp).assertFalse()
      }
      // 4. 再刷新：服务端确认分数 4、未投
      const afterCancelRefresh: VoteSnapshot | undefined = reconcileVoteSnapshot('u1', 10, 4, 0, false, false)
      expect(afterCancelRefresh !== undefined).assertTrue()
      if (afterCancelRefresh !== undefined) {
        expect(afterCancelRefresh.score).assertEqual(4)
        expect(afterCancelRefresh.votedUp).assertFalse()
      }
      // 5. 再点赞：应以 4 为基准加 1 = 5
      publishVoteSnapshot('u1', 10, true, false, 5, 0)
      latest = readVoteSnapshot('u1', 10)
      expect(latest !== undefined).assertTrue()
      if (latest !== undefined) {
        expect(latest.score).assertEqual(5)
        expect(latest.votedUp).assertTrue()
        expect(latest.votedDown).assertFalse()
      }
    })

    it('reconcilesExistingPollSnapshotWithParsedVoteData', 0, (): void => {
      /** 主楼投票刷新：已有投票帖快照用新 vote 解析出的票数覆盖，保留 submitted 且推进序号。 */
      clearAllVoteSnapshots()
      const oldInfo: VoteInfo = new VoteInfo()
      oldInfo.type = 0
      oldInfo.voteSum = 1
      oldInfo.userSum = 1
      const oldOption: VoteOption = new VoteOption()
      oldOption.id = '7'
      oldOption.title = '选项一'
      oldOption.voteNum = 1
      oldInfo.options = [oldOption]
      const published: PollVoteSnapshot = publishPollSnapshot('u1', 42, oldInfo, true)

      const reconciled: PollVoteSnapshot | undefined =
        reconcilePollSnapshot('u1', 42, '7~选项一~_7~6,0,6')
      expect(reconcilePollSnapshot('u2', 42, '7~选项一~_7~6,0,6') === undefined).assertTrue()
      expect(reconciled !== undefined).assertTrue()
      if (reconciled !== undefined) {
        expect(reconciled.serial > published.serial).assertTrue()
        expect(reconciled.submitted).assertTrue()
        expect(reconciled.voteData.options.length).assertEqual(1)
        expect(reconciled.voteData.options[0].voteNum).assertEqual(6)
        expect(reconciled.voteData.voteSum).assertEqual(6)
        expect(reconciled.voteData.userSum).assertEqual(6)
      }
      const latest: PollVoteSnapshot | undefined = readPollSnapshot('u1', 42)
      expect(latest !== undefined).assertTrue()
      if (latest !== undefined) {
        expect(latest.voteData.voteSum).assertEqual(6)
        expect(latest.submitted).assertTrue()
      }
    })

    it('keepsSubmittedFalseWhenReconcilingUnsubmittedPoll', 0, (): void => {
      /** 对账保留原 submitted 状态：未投不会因刷新被标记已投。 */
      clearAllVoteSnapshots()
      const info: VoteInfo = new VoteInfo()
      info.voteSum = 2
      publishPollSnapshot('u1', 42, info, false)
      const reconciled: PollVoteSnapshot | undefined =
        reconcilePollSnapshot('u1', 42, '7~选项一~_7~6,0,6')
      expect(reconciled !== undefined).assertTrue()
      if (reconciled !== undefined) {
        expect(reconciled.submitted).assertFalse()
        expect(reconciled.voteData.voteSum).assertEqual(6)
      }
    })

    it('ignoresPollReconcileWhenAbsentOrUnparsable', 0, (): void => {
      /** 无快照不创建；vote 不可解析时保持已有快照不变。 */
      clearAllVoteSnapshots()
      expect(reconcilePollSnapshot('u1', 42, '7~选项一~_7~6,0,6') === undefined).assertTrue()
      expect(readPollSnapshot('u1', 42) === undefined).assertTrue()

      const info: VoteInfo = new VoteInfo()
      info.voteSum = 3
      info.userSum = 2
      const published: PollVoteSnapshot = publishPollSnapshot('u1', 42, info, false)
      expect(reconcilePollSnapshot('u1', 42, '') === undefined).assertTrue()
      expect(reconcilePollSnapshot('u1', 42, 'max_select~1') === undefined).assertTrue()
      const latest: PollVoteSnapshot | undefined = readPollSnapshot('u1', 42)
      expect(latest !== undefined).assertTrue()
      if (latest !== undefined) {
        expect(latest.voteData.voteSum).assertEqual(3)
        expect(latest.submitted).assertFalse()
        expect(latest.serial).assertEqual(published.serial)
      }
    })
  })
}
