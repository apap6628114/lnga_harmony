import type { TopicListInfo } from '../../model/Topic'
import { parseHotSubjectList, parseSubjectList, parseToppedList } from '../AppSubjectListParser'

/** 参数只包含响应和筛选快照。避免把页面、登录状态或响应式集合传入工作线程。 */
@Concurrent
function parseSubjectTask(raw: Record<string, Object>, kind: string, page: number,
  blockedIds: string[], keywords: string[]): TopicListInfo | null {
  const blacklist = new Set<string>(blockedIds)
  if (kind === 'hot') return parseHotSubjectList(raw, blacklist, keywords, page)
  if (kind === 'topped') return parseToppedList(raw, blacklist, keywords, page)
  return parseSubjectList(raw, blacklist, keywords, page)
}

export { parseSubjectTask }
