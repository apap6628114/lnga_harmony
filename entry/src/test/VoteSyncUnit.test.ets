import { describe, it, expect } from '@ohos/hypium'
import { VoteInfo, VoteOption } from '../main/ets/model/Vote'
import {
  clearAllVoteSnapshots,
  cloneVoteInfo,
  PollVoteSnapshot,
  publishPollSnapshot,
  publishVoteSnapshot,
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
}
