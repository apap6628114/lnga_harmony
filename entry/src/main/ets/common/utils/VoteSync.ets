import { VoteInfo, VoteOption } from '../../model/Vote'

/**
 * 投票状态跨实例同步的轻量快照层（页面与引用弹窗共用）。
 *
 * 引用弹窗复用页面的 `PostItem`，但每个 `PostItem` / `PostPoll` 实例都持有自己的局部
 * 乐观状态。投票成功后只在发起实例里更新局部状态，会导致页面列表、其他已打开的
 * 引用弹窗与弹窗自身显示不一致。这里把“最近一次成功的投票结果”按账号 + pid（投票帖
 * 按账号 + tid）保存为内存快照，由调用方递增 AppStorage 版本号触发所有已挂载实例按
 * 快照同步；纯数据结构不依赖 UI / AppStorage，便于单测。
 */

/** 点赞/点踩状态广播使用的 AppStorage 版本键。 */
export const THREAD_VOTE_VERSION_KEY: string = 'threadVoteVersion'

/** 投票帖提交状态广播使用的 AppStorage 版本键。 */
export const POLL_VOTE_VERSION_KEY: string = 'pollVoteVersion'

/** 一个楼层的点赞/点踩最新状态与分数快照。 */
export class VoteSnapshot {
  /** 点赞分数。 */
  score: number = 0
  /** 点踩分数。 */
  score2: number = 0
  /** 是否已点赞。 */
  votedUp: boolean = false
  /** 是否已点踩。 */
  votedDown: boolean = false
  /** 递增序号，用于区分“本次新快照”和旧快照。 */
  serial: number = 0
}

/** 一个投票帖的最新票数/选项与已投状态快照。 */
export class PollVoteSnapshot {
  /** 主题 ID。 */
  tid: number = 0
  /** 提交后的投票数据（含乐观更新后的票数）。 */
  voteData: VoteInfo = new VoteInfo()
  /** 当前账号是否已投。 */
  submitted: boolean = false
  /** 递增序号，用于只应用新快照。 */
  serial: number = 0
}

const voteSnapshots: Map<string, VoteSnapshot> = new Map()
const pollSnapshots: Map<string, PollVoteSnapshot> = new Map()
let voteSerial: number = 0
let pollSerial: number = 0

function voteKey(scope: string, pid: number): string {
  return scope + ':' + String(pid)
}

function pollKey(scope: string, tid: number): string {
  return scope + ':' + String(tid)
}

/**
 * 读取指定账号下某楼层的投票快照。
 *
 * @param scope - 账号作用域（通常为当前登录 uid）
 * @param pid - 楼层 pid
 * @returns 快照；未发生过投票时返回 undefined
 */
export function readVoteSnapshot(scope: string, pid: number): VoteSnapshot | undefined {
  return voteSnapshots.get(voteKey(scope, pid))
}

/**
 * 发布一次成功的点赞/点踩结果并返回新快照。
 *
 * @param scope - 账号作用域
 * @param pid - 楼层 pid
 * @param votedUp - 是否已点赞
 * @param votedDown - 是否已点踩
 * @param score - 最新点赞分数
 * @param score2 - 最新点踩分数
 * @returns 新快照
 */
export function publishVoteSnapshot(scope: string, pid: number, votedUp: boolean,
  votedDown: boolean, score: number, score2: number): VoteSnapshot {
  voteSerial++
  const snapshot: VoteSnapshot = new VoteSnapshot()
  snapshot.score = score
  snapshot.score2 = score2
  snapshot.votedUp = votedUp
  snapshot.votedDown = votedDown
  snapshot.serial = voteSerial
  voteSnapshots.set(voteKey(scope, pid), snapshot)
  return snapshot
}

/**
 * 清空全部投票快照（打开/切换帖子时调用，避免沿用上一会话的乐观分数）。
 */
export function clearVoteSnapshots(): void {
  voteSnapshots.clear()
}

/**
 * 深拷贝投票数据：避免快照与组件持有的可变对象互相污染。
 *
 * @param src - 源投票数据
 * @returns 拷贝后的投票数据
 */
export function cloneVoteInfo(src: VoteInfo): VoteInfo {
  const copy: VoteInfo = new VoteInfo()
  copy.raw = src.raw
  copy.type = src.type
  copy.opt = src.opt
  copy.maxSelect = src.maxSelect
  copy.min = src.min
  copy.max = src.max
  copy.end = src.end
  copy.priv = src.priv
  copy.done = src.done
  copy.userSum = src.userSum
  copy.voteSum = src.voteSum
  copy.scoSum = src.scoSum
  const options: VoteOption[] = []
  for (let i: number = 0; i < src.options.length; i++) {
    const source: VoteOption = src.options[i]
    const option: VoteOption = new VoteOption()
    option.id = source.id
    option.title = source.title
    option.voteNum = source.voteNum
    option.scoNum = source.scoNum
    options.push(option)
  }
  copy.options = options
  return copy
}

/**
 * 读取指定账号下某投票帖的最新快照。
 *
 * @param scope - 账号作用域（通常为当前登录 uid）
 * @param tid - 主题 ID
 * @returns 快照；未提交过时返回 undefined
 */
export function readPollSnapshot(scope: string, tid: number): PollVoteSnapshot | undefined {
  return pollSnapshots.get(pollKey(scope, tid))
}

/**
 * 发布一次投票帖提交结果（成功或服务端判定已投）。
 *
 * @param scope - 账号作用域
 * @param tid - 主题 ID
 * @param voteData - 最新投票数据（内部深拷贝保存）
 * @param submitted - 是否已投
 * @returns 新快照
 */
export function publishPollSnapshot(scope: string, tid: number, voteData: VoteInfo,
  submitted: boolean): PollVoteSnapshot {
  pollSerial++
  const snapshot: PollVoteSnapshot = new PollVoteSnapshot()
  snapshot.tid = tid
  snapshot.voteData = cloneVoteInfo(voteData)
  snapshot.submitted = submitted
  snapshot.serial = pollSerial
  pollSnapshots.set(pollKey(scope, tid), snapshot)
  return snapshot
}

/**
 * 清空全部投票帖快照（打开/切换帖子时调用）。
 */
export function clearPollSnapshots(): void {
  pollSnapshots.clear()
}

/**
 * 同时清空点赞/点踩与投票帖快照（页面加载/切换帖子时调用）。
 */
export function clearAllVoteSnapshots(): void {
  clearVoteSnapshots()
  clearPollSnapshots()
}
