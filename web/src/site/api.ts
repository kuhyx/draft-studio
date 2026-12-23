/**
 * lib/api.ts for the browser version (aliased in astro.config.mjs): the server's routes (api.py, store.py,
 * intakeapi.py, proposalapi.py, approval.py, assets.py) over IndexedDB. Claude is replaced by the visitor's
 * own chatbot (dialog.ts). Positions are UTF-16 units, which is what JS strings count.
 */
import { ApiError, StaleError } from '../lib/api'
import type { DraftState, Kind, ListItem, Meta, Proposal, Step, Version } from '../lib/api'
import { assetSources } from '../lib/images'
import './touch.css'
import * as db from './db'
import { askChatbot } from './dialog'
import { exportDocument, titleOf } from './exportDoc'
import { changed } from './feed'
import { missingAssets, restore as keepImages, stripInvented, substitute } from './links'
import { fullPrompt, MAX_INTAKE_ROUNDS, parse, type Ctx, type Step as ModelStep } from './prompt'
import { accepted, add, changes, claudeAfter, empty, rejected, shift } from './proposals'
import { previewOf } from './preview'
import { apply, assetKey, assets, change, copy, key, now, read, seeded, stateOf, type Record_ } from './store'

export { ApiError, StaleError, stateSchema, fileName } from '../lib/api'
export type * from '../lib/api'
export const hasGmail = Boolean(0)

const LOCALES = ['en', 'pl']
const MAX_ASSET_BYTES = 10 * 1024 * 1024

const context = async (r: Record_, more: Partial<Ctx> = {}): Promise<Ctx> => ({
  kind: r.meta.kind,
  lang: r.meta.lang,
  brief: r.meta.brief,
  intake: r.meta.intake.map((i) => ({ q: i.q, a: i.a ?? '' })),
  text: r.text,
  subject: r.meta.subject,
  assets: await assets(r.meta.id),
  ...more,
})

/** One model call: the visitor carries the prompt to a chatbot and the reply back. */
async function model<T>(step: ModelStep, ctx: Ctx, read_: (reply: string) => T): Promise<T> {
  const out = await askChatbot(fullPrompt(step, ctx), read_)
  if (out === null) throw new ApiError('cancelled')
  return out
}

/** links.py on an answer: no made-up image, no screenshot marker (nothing here can take one). */
function clean(answer: string, stored: readonly string[], kuhy: string): [string, string[]] {
  const [first, stripped] = stripInvented(answer, stored, kuhy)
  const [text] = substitute(first, new Map())
  return [text, stripped]
}

async function nextStep(id: string): Promise<Step> {
  let r = await read(id)
  const rounds = new Set(r.meta.intake.map((i) => i.round)).size
  if (rounds < MAX_INTAKE_ROUNDS) {
    const result = await model('intake', await context(r), parse.intake)
    const state = await change(id, (rec) => {
      if (!rec.meta.lang) apply(rec, { lang: result.lang }, 'lang')
      if (!result.questions.length) return stateOf(rec)
      const pending = result.questions.map((q) => ({ q, a: null, round: rounds }))
      return apply(rec, { intake: [...rec.meta.intake, ...pending], phase: 'intake' }, 'intake')
    })
    if (result.questions.length) return { questions: result.questions, state, stripped: [], dropped: [] }
    r = await read(id)
  }
  const draft = await model('draft', await context(r), parse.draft)
  const stored = await assets(id)
  const own = [r.meta.brief, r.text, ...r.meta.intake.map((i) => i.a ?? '')].join('\n')
  const [text, stripped] = clean(draft.text, stored, own)
  const state = await change(id, (rec) => {
    const patch: Record<string, unknown> = { text, phase: 'editing', claude: text ? [[0, text.length]] : [] }
    if (rec.meta.kind === 'mail' && rec.meta.subjectAuthor !== 'you' && draft.subject) patch.subject = draft.subject
    return apply(rec, patch, 'draft')
  })
  return { questions: [], state, stripped, dropped: [] }
}

async function propose(
  id: string,
  asked: string,
  from: number,
  to: number,
  instruction: string,
  previous?: string,
  revises: readonly number[] = [],
): Promise<Proposal> {
  const r = await read(id)
  const ctx = await context(r, { text: asked, sel: [from, to], instruction, previous })
  const answer = await model('rewrite', ctx, parse.rewrite)
  const stored = await assets(id)
  const span = asked.slice(from, to)
  const own = `${span}\n${previous ?? ''}`
  let [text, stripped] = clean(answer, stored, own)
  const [kept, extra] = keepImages(text, [span, previous ?? ''], instruction)
  if (extra.size) text = substitute(kept, extra)[0]
  const [last, more] = stripInvented(text, stored, own)
  text = last
  stripped = [...stripped, ...more]
  const outcome = await change(id, (rec): Proposal['outcome'] => {
    const moved = shift(changes(asked, rec.text), from, to)
    if (!moved) return 'stale'
    const landed = add(rec.prop, ...moved, text, revises, rec.text.slice(...moved))
    rec.prop = landed.data
    return landed.outcome
  })
  return { replacement: text, from, to, outcome, stripped, dropped: [], partial: false }
}

/** proposals.find: the proposal, unless it is gone or was revised since the page saw it. */
function find(r: Record_, pid: number, rev: number) {
  const found = r.prop.list.find((p) => p.id === pid)
  if (!found) throw new ApiError('no-proposal')
  if (found.rev !== rev) throw new StaleError(stateOf(r))
  return found
}

const dataUrl = (file: Blob) =>
  new Promise<string>((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      resolve(reader.result as string)
    }
    reader.onerror = () => {
      reject(new ApiError('bad-image'))
    }
    reader.readAsDataURL(file)
  })

/** assets.py `sniff_image`: the type from the magic bytes, never from the name. */
export function sniff(b: Uint8Array): string | null {
  const head = String.fromCharCode(...b.subarray(0, 12))
  if (head.startsWith('\x89PNG\r\n\x1a\n')) return 'png'
  if (head.startsWith('\xff\xd8\xff')) return 'jpg'
  if (head.startsWith('GIF87a') || head.startsWith('GIF89a')) return 'gif'
  return head.startsWith('RIFF') && head.slice(8) === 'WEBP' ? 'webp' : null
}

async function upload(id: string, file: File): Promise<{ name: string; md: string }> {
  if (file.size > MAX_ASSET_BYTES) throw new ApiError('too-large')
  const bytes = new Uint8Array(await file.arrayBuffer())
  const kind = sniff(bytes)
  if (!kind) throw new ApiError('bad-image')
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))
  const digest = [...hash].map((x) => x.toString(16).padStart(2, '0')).join('')
  const stem = file.name.replace(/\.[^.]*$/, '').replace(/[^A-Za-z0-9_-]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 60)
  const name = `${stem || 'image'}-${digest.slice(0, 12)}.${kind}`
  await read(id)
  const url = await dataUrl(new Blob([bytes], { type: `image/${kind === 'jpg' ? 'jpeg' : kind}` }))
  await db.put(assetKey(id, name), url)
  assetSources.set(`${id}/${name}`, url)
  return { name, md: `![](assets/${name})` }
}

/** The approved draft through the browser's own print dialog ("save as PDF"). */
async function pdf(id: string): Promise<null> {
  const r = await read(id)
  if (r.meta.phase !== 'approved') throw new ApiError('bad-phase')
  await assets(id)
  const title = titleOf(r.meta.subject, r.text)
  const html = exportDocument(title, r.meta.lang, r.text, (name) => assetSources.get(`${id}/${name}`) ?? null)
  const frame = document.createElement('iframe')
  frame.id = 'print'
  frame.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0'
  document.querySelector('#print')?.remove()
  frame.addEventListener('load', () => {
    frame.contentWindow?.focus()
    frame.contentWindow?.print()
    document.body.dataset.pdf = title
  })
  frame.srcdoc = html
  document.body.append(frame)
  return null
}

const unavailable = () => Promise.reject(new ApiError('server'))

export const api = {
  list: async (): Promise<ListItem[]> => {
    await seeded()
    const records = await Promise.all((await db.keys('draft:')).map((k) => db.get<Record_>(k)))
    return records
      .filter((r) => r !== undefined)
      .map((r) => ({ ...copy(r.meta), preview: previewOf(r.text) }))
      .sort((a, b) => b.updated - a.updated)
  },
  create: async (kind: Kind): Promise<Meta> => {
    await seeded()
    const id = [...crypto.getRandomValues(new Uint8Array(6))].map((x) => x.toString(16).padStart(2, '0')).join('')
    const meta: Meta = {
      id,
      kind,
      lang: '',
      to: '',
      subject: '',
      toAuthor: 'you',
      subjectAuthor: 'claude',
      gmailDraftId: '',
      brief: '',
      intake: [],
      phase: 'brief',
      asks: [],
      claude: [],
      version: 0,
      updated: now(),
    }
    const history: Version[] = [{ v: 0, ts: now(), type: 'create', text: '', claude: [] }]
    await db.put(key(id), { meta, text: '', history, prop: empty() } satisfies Record_)
    changed(id)
    return copy(meta)
  },
  remove: async (id: string) => {
    await db.locked(async () => {
      const r = await read(id)
      await db.put(`trash:${id}`, r)
      await db.remove(key(id))
    })
    changed(id)
    return { ok: true }
  },
  get: async (id: string): Promise<DraftState> => {
    const r = await read(id)
    await assets(id)
    return stateOf(r)
  },
  save: (id: string, patch: Record<string, unknown>) => change(id, (r) => apply(r, patch, 'edit')),
  history: async (id: string): Promise<Version[]> => copy((await read(id)).history),
  restore: (id: string, v: number) =>
    change(id, (r) => {
      const old = r.history.findLast((h) => h.v === v && h.text !== undefined) as Record<string, unknown> | undefined
      if (!old) throw new ApiError('not-found')
      const patch = Object.fromEntries(
        ['text', 'claude', 'to', 'subject', 'toAuthor', 'subjectAuthor'].filter((k) => k in old).map((k) => [k, old[k]]),
      )
      const versions = r.history.length
      const state = apply(r, patch, 'restore')
      if (r.history.length > versions) Object.assign(r.history[versions], { from: v })
      return state
    }),
  brief: async (id: string, brief: string): Promise<Step> => {
    if (!brief.trim()) throw new ApiError('bad-brief')
    await change(id, (r) => apply(r, { brief, intake: [] }, 'brief'))
    return nextStep(id)
  },
  intake: async (id: string, answers: string[]): Promise<Step> => {
    await change(id, (r) => {
      let next = 0
      const items = r.meta.intake.map((i) => (i.a === null ? { ...i, a: answers[next++] ?? '' } : i))
      apply(r, { intake: items }, 'intake')
    })
    return nextStep(id)
  },
  ask: async (id: string, text: string, from: number, to: number, question: string) => {
    if (!question.trim()) throw new ApiError('bad-question')
    const ctx = await context(await read(id), { text, sel: [from, to], instruction: question })
    const answer = await model('ask', ctx, parse.ask)
    const entry = { from, to, span: text.slice(from, to), question, answer, ts: now() }
    await change(id, (r) => {
      r.meta.asks.push(entry)
      r.history.push({ type: 'ask', ...entry })
    })
    return entry
  },
  propose,
  accept: (id: string, pid: number, rev: number, text?: string) =>
    change(id, (r) => {
      const found = find(r, pid, rev)
      const span = text ?? found.replacement
      if (span === r.text.slice(found.from, found.to)) return stateOf(r)
      const claude = claudeAfter(r.meta.claude, found.from, found.to, span.length)
      const next = r.text.slice(0, found.from) + span + r.text.slice(found.to)
      r.prop = accepted(r.prop, found, span)
      return apply(r, { text: next, claude }, 'accept', false)
    }),
  reject: (id: string, pid: number, rev: number, replacement?: string) =>
    change(id, (r) => {
      const found = find(r, pid, rev)
      r.prop = rejected(r.prop, found, replacement, r.text.slice(found.from, found.to))
      return stateOf(r)
    }),
  // No screenshots here, so no answer is ever held and no capture is asked for.
  held: () => Promise.resolve({ held: [], released: [] }),
  retry: unavailable,
  login: unavailable,
  grant: unavailable,
  deny: unavailable,
  collect: () => Promise.resolve(0),
  gmail: unavailable,
  pdf,
  approve: (id: string, seen: string) =>
    assets(id).then((stored) =>
      change(id, (r) => {
        if (r.meta.phase !== 'editing' && r.meta.phase !== 'approved') throw new ApiError('bad-phase')
        if (r.text !== seen) throw new ApiError('stale')
        if (missingAssets(seen, stored).length) throw new ApiError('missing-asset')
        r.meta.phase = 'approved'
        r.history.push({ ts: now(), type: 'approve' })
        return stateOf(r)
      }),
    ),
  unapprove: (id: string) =>
    change(id, (r) => {
      if (r.meta.phase === 'approved') r.meta.phase = 'editing'
      return stateOf(r)
    }),
  upload,
  locales: () => Promise.resolve(LOCALES),
  version: () => Promise.resolve(document.documentElement.dataset.build ?? ''),
}
