/** The drafts in IndexedDB and store.py's rules for changing one; api.ts is the routes on top. */
import { ApiError, StaleError } from '../lib/api'
import type { DraftState, Meta, Version } from '../lib/api'
import { assetSources } from '../lib/images'
import * as db from './db'
import { changed } from './feed'
import { dropped, remap, revived, type Pending } from './proposals'
import { sample } from './sample'

const FIELDS = ['claude', 'to', 'subject', 'lang', 'brief', 'phase', 'toAuthor', 'subjectAuthor', 'intake'] as const

export interface Record_ {
  meta: Meta
  text: string
  history: Version[]
  prop: Pending
}

export const now = () => Date.now() / 1000
export const key = (id: string) => `draft:${id}`
export const assetKey = (id: string, name: string) => `asset:${id}/${name}`
export const copy = <T>(v: T): T => structuredClone(v)

/** An empty database gets one invented draft with a pending change to try. */
let ready: Promise<void> | null = null
export const seeded = () =>
  (ready ??= db.locked(async () => {
    if (await db.get<boolean>('seeded')) return
    const rec = sample(navigator.language, now())
    await db.put(key(rec.meta.id), rec)
    await db.put('seeded', true)
  }))

export async function read(id: string): Promise<Record_> {
  await seeded()
  const rec = await db.get<Record_>(key(id))
  if (!rec) throw new ApiError('not-found')
  return rec
}

export const stateOf = (r: Record_): DraftState =>
  copy({
    meta: r.meta,
    text: r.text,
    claude: r.meta.claude,
    approved: r.meta.phase === 'approved',
    proposals: r.prop.list,
    gone: r.prop.gone,
  })

/** One read-change-write of a draft; `work` changes `r` in place. */
export async function change<T>(id: string, work: (r: Record_) => T): Promise<T> {
  await seeded()
  const out = await db.locked(async () => {
    const r = await read(id)
    const result = work(r)
    r.meta.updated = now()
    await db.put(key(id), r)
    return result
  })
  changed(id)
  return out
}

/** Store.save: apply a patch, carry the pending proposals along, add a version when anything changed. */
export function apply(r: Record_, patch: Record<string, unknown>, kind: string, remapPending = true): DraftState {
  const meta = r.meta as unknown as Record<string, unknown>
  if (typeof patch.base === 'number' && patch.base !== r.meta.version) throw new StaleError(stateOf(r))
  if (patch.phase === 'approved') throw new ApiError('bad-phase')
  const before = { text: r.text, to: r.meta.to, subject: r.meta.subject }
  let differs = false
  if (typeof patch.text === 'string' && patch.text !== r.text) {
    r.text = patch.text
    differs = true
  }
  for (const field of FIELDS) {
    if (patch[field] === undefined || JSON.stringify(patch[field]) === JSON.stringify(meta[field])) continue
    meta[field] = copy(patch[field])
    differs = true
  }
  const touched = r.text !== before.text || r.meta.to !== before.to || r.meta.subject !== before.subject
  if (touched && r.meta.phase === 'approved') r.meta.phase = 'editing'
  if (r.meta.phase !== 'approved') delete r.meta.approvedSha256
  const mapped = remapPending ? remap(r.prop, before.text, r.text) : r.prop
  const revive = (patch.revive ?? []) as Parameters<typeof revived>[1]
  r.prop = dropped(revived(mapped, revive, r.text), (patch.drop ?? []) as number[])
  if (differs) {
    r.meta.version += 1
    r.history.push(
      copy({
        v: r.meta.version,
        ts: now(),
        type: kind,
        text: r.text,
        claude: r.meta.claude,
        to: r.meta.to,
        subject: r.meta.subject,
        toAuthor: r.meta.toAuthor,
        subjectAuthor: r.meta.subjectAuthor,
      }),
    )
  }
  return stateOf(r)
}

/** The stored image names; their data URLs go to the editor's image widgets. */
export async function assets(id: string): Promise<string[]> {
  const prefix = assetKey(id, '')
  const names: string[] = []
  for (const k of await db.keys(prefix)) {
    const name = k.slice(prefix.length)
    const url = await db.get<string>(k)
    if (url) assetSources.set(`${id}/${name}`, url)
    names.push(name)
  }
  return names
}
