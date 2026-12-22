/** draft_studio/proposals.py for the browser version. Strings here are UTF-16 already. */
import type { PendingProposal } from '../lib/apiSchemas'
import { opcodes } from './difflib'

export interface Pending {
  seq: number
  list: PendingProposal[]
  gone: Record<string, string>
}
type Change = [number, number, number]

const KEEP = 50
const DIFF_LIMIT = 2_000_000

export const empty = (): Pending => ({ seq: 1, list: [], gone: {} })
const recent = (gone: Record<string, string>) => Object.fromEntries(Object.entries(gone).slice(-KEEP))

export function changes(old: string, next: string): Change[] {
  // By code point, like Python: a surrogate pair is never split.
  const a = Array.from(old)
  const b = Array.from(next)
  let head = 0
  while (head < Math.min(a.length, b.length) && a[head] === b[head]) head++
  let tail = 0
  while (tail < Math.min(a.length, b.length) - head && a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail++
  const midA = a.slice(head, a.length - tail)
  const midB = b.slice(head, b.length - tail)
  if (!midA.length && !midB.length) return []
  const ops =
    midA.length * midB.length > DIFF_LIMIT
      ? [[0, midA.length, 0, midB.length]]
      : opcodes(midA, midB)
          .filter((o) => o[0] !== 'equal')
          .map((o) => [o[1], o[2], o[3], o[4]])
  return ops.map(([i1, i2, j1, j2]) => {
    const from = a.slice(0, head + i1).join('').length
    const to = a.slice(0, head + i2).join('').length
    return [from, to, b.slice(head + j1, head + j2).join('').length - (to - from)]
  })
}

export function shift(regions: Change[], start: number, end: number): [number, number] | null {
  if (regions.some(([a, b]) => a <= end && b >= start)) return null
  const moved = regions.reduce((sum, [, b, delta]) => (b < start ? sum + delta : sum), 0)
  return [start + moved, end + moved]
}

export function remap(data: Pending, old: string, next: string): Pending {
  const regions = changes(old, next)
  if (!regions.length) return data
  const kept: PendingProposal[] = []
  const gone = { ...data.gone }
  for (const p of data.list) {
    const moved = shift(regions, p.from, p.to)
    if (moved) kept.push({ ...p, from: moved[0], to: moved[1] })
    else gone[String(p.id)] = 'stale'
  }
  return { ...data, list: kept, gone: recent(gone) }
}

export function add(
  data: Pending,
  start: number,
  end: number,
  replacement: string,
  revises: readonly number[],
  span: string,
  missing: string[] = [],
): { data: Pending; outcome: 'ok' | 'gone' | 'overlap'; id: number | null } {
  if (!revises.every((r) => data.list.some((p) => p.id === r))) return { data, outcome: 'gone', id: null }
  const others = data.list.filter((p) => !revises.includes(p.id))
  if (others.some((p) => start < p.to && p.from < end)) return { data, outcome: 'overlap', id: null }
  const rev = Math.max(0, ...data.list.filter((p) => revises.includes(p.id)).map((p) => p.rev)) + 1
  const id = revises.length ? revises[0] : data.seq
  const added = replacement === span ? [] : [{ id, from: start, to: end, replacement, rev, missing }]
  const seq = revises.length ? data.seq : data.seq + 1
  const list = [...others, ...added].sort((x, y) => x.from - y.from)
  return { data: { ...data, seq, list }, outcome: 'ok', id: added.length ? id : null }
}

export function accepted(data: Pending, p: PendingProposal, span: string): Pending {
  const delta = span.length - (p.to - p.from)
  const list: PendingProposal[] = []
  for (const q of data.list) {
    if (q.id === p.id) {
      if (span !== p.replacement) list.push({ ...p, to: p.from + span.length, rev: p.rev + 1 })
    } else if (q.from >= p.to) list.push({ ...q, from: q.from + delta, to: q.to + delta })
    else list.push(q)
  }
  const gone = span === p.replacement ? { ...data.gone, [String(p.id)]: 'accepted' } : data.gone
  return { ...data, list, gone: recent(gone) }
}

export function rejected(data: Pending, p: PendingProposal, replacement: string | undefined, span: string): Pending {
  if (replacement !== undefined && replacement !== span) {
    return { ...data, list: data.list.map((q) => (q.id === p.id ? { ...q, replacement, rev: q.rev + 1 } : q)) }
  }
  const list = data.list.filter((q) => q.id !== p.id)
  return { ...data, list, gone: recent({ ...data.gone, [String(p.id)]: 'rejected' }) }
}

export function revived(data: Pending, items: readonly Partial<PendingProposal>[], text: string): Pending {
  const list = [...data.list]
  const gone = { ...data.gone }
  for (const item of items) {
    const { id, from, to, replacement } = item
    if (id === undefined || from === undefined || to === undefined || replacement === undefined) continue
    const clear = list.every((q) => to <= q.from || q.to <= from)
    if (!['stale', 'rejected'].includes(gone[String(id)]) || !(0 <= from && from <= to && to <= text.length) || !clear)
      continue
    list.push({ id, from, to, replacement, rev: (item.rev ?? 0) + 1, missing: item.missing ?? [] })
    Reflect.deleteProperty(gone, String(id))
  }
  if (list.length === data.list.length) return data
  return { ...data, list: list.sort((x, y) => x.from - y.from), gone }
}

export function dropped(data: Pending, ids: readonly number[]): Pending {
  const hit = data.list.filter((p) => ids.includes(p.id))
  if (!hit.length) return data
  const gone = recent({ ...data.gone, ...Object.fromEntries(hit.map((p) => [String(p.id), 'rejected'])) })
  return { ...data, list: data.list.filter((p) => !ids.includes(p.id)), gone }
}

export function claudeAfter(ranges: [number, number][], start: number, end: number, size: number): [number, number][] {
  const delta = size - (end - start)
  const out: [number, number][] = []
  for (const [a, b] of ranges) {
    if (b <= start) out.push([a, b])
    else if (a >= end) out.push([a + delta, b + delta])
    else {
      if (a < start) out.push([a, start])
      if (b > end) out.push([start + size, b + delta])
    }
  }
  if (size) out.push([start, start + size])
  const merged: [number, number][] = []
  for (const [a, b] of out.sort((x, y) => x[0] - y[0] || x[1] - y[1])) {
    const last = merged.at(-1)
    if (last && a <= last[1]) last[1] = Math.max(last[1], b)
    else merged.push([a, b])
  }
  return merged
}
