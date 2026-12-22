/** draft_studio/links.py, shotreq.substitute and keepimg.py: what happens to an answer before it is shown. */
import { opcodes } from './difflib'

const ASSET_TARGET = /\]\(\s*<?(?:\.\/)?assets\/([^)\s>]*)/g
const IMAGE_SRC = /!\[[^\]\n]*\]\(\s*<?([^)\s>]*)/g
const ASSET_PREFIX = /^(?:\.\/)?assets\//
const TOKEN = /(!?)\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\s*\)/g
const BARE = /^\s*(?:[-*+>]|\d+[.)])?\s*$/
const NO_SPACE_BEFORE = '.,;:!?)]'

const unique = (items: string[]) => [...new Set(items)]
const all = (re: RegExp, text: string) => Array.from(text.matchAll(re), (m) => m[1])
const key = (src: string) => (ASSET_PREFIX.test(src) && src.startsWith('./') ? src.slice(2) : src)

export function missingAssets(text: string, stored: readonly string[]): string[] {
  return unique(all(ASSET_TARGET, text).filter((n) => !stored.includes(n)))
}

function unallowed(text: string, stored: readonly string[], ok: Set<string>): string[] {
  const missing = missingAssets(text, stored).map((n) => `assets/${n}`)
  const foreign = all(IMAGE_SRC, text).filter((s) => !ASSET_PREFIX.test(s))
  return unique([...missing, ...foreign]).filter((k) => !ok.has(k))
}

function cut(left: string, right: string): [string, number] {
  let head = left
  if (left.trim()) {
    head = left.replace(/[ \t]+$/, '')
    const tail = right.replace(/^[ \t]+/, '')
    if (tail && !NO_SPACE_BEFORE.includes(tail[0]) && !'(['.includes(head.slice(-1))) head += ' '
  }
  return [head + right.replace(/^[ \t]+/, ''), head.length]
}

function stripLine(line: string, ok: Set<string>, stored: readonly string[], out: string[]): string {
  let pos = 0
  for (;;) {
    TOKEN.lastIndex = pos
    const m = TOKEN.exec(line)
    if (!m) return line
    const [whole, bang, words, src] = m
    const k = key(src)
    const asset = ASSET_PREFIX.test(src)
    const kept = ok.has(k) || (asset && stored.includes(k.replace(/^assets\//, '')))
    const end = m.index + whole.length
    if (kept || !(bang || asset)) pos = end
    else if (bang || !words) {
      out.push(whole)
      ;[line, pos] = cut(line.slice(0, m.index), line.slice(end))
    } else {
      out.push(whole)
      pos = m.index + words.length
      line = line.slice(0, m.index) + words + line.slice(end)
    }
  }
}

export function dropLines(lines: (string | null)[]): string[] {
  const out: string[] = []
  let i = 0
  while (i < lines.length) {
    let j = i
    while (j < lines.length && !(lines[j] ?? '').trim()) j++
    if (j === i) {
      out.push(lines[i] ?? '')
      i++
      continue
    }
    const run = lines.slice(i, j)
    const gone = run.flatMap((item, k) => (item === null ? [k] : []))
    if (!gone.length) out.push(...run.map((item) => item ?? ''))
    else {
      const before = gone[0]
      const after = run.length - gone[gone.length - 1] - 1
      const keep = j === lines.length ? after : i === 0 ? before : Math.max(before, after)
      out.push(...Array<string>(keep).fill(''))
    }
    i = j
  }
  return out
}

/** Thrown when an invented link survives the cut: the whole answer is refused. */
export class LinkError extends Error {}

export function stripInvented(text: string, stored: readonly string[], kuhy = ''): [string, string[]] {
  const ok = new Set([...all(ASSET_TARGET, kuhy).map((n) => `assets/${n}`), ...all(IMAGE_SRC, kuhy).map(key)])
  const stripped: string[] = []
  const lines = text.split('\n').map((line) => {
    const before = stripped.length
    const clean = stripLine(line, ok, stored, stripped)
    return stripped.length > before && BARE.test(clean) ? null : clean
  })
  const out = stripped.length ? dropLines(lines).join('\n') : text
  if (unallowed(out, stored, ok).length) throw new LinkError('invented image link')
  return [out, stripped]
}

const MARKER = /\[\[\[\s*IMG\s*:([^\]\n]*)\]\]\]/g
const MARKERISH = /\[\[\[\s*IMG/i

/** (text with each marker swapped for its image or cut, keys of the cut ones). */
export function substitute(text: string, done: ReadonlyMap<string, string>): [string, string[]] {
  const gone: string[] = []
  const lines = text.split('\n').map((line) => {
    const keys = all(MARKER, line).map((k) => k.trim())
    gone.push(...keys.filter((k) => !done.has(k)))
    const out = line.replace(MARKER, (_, k: string) => done.get(k.trim()) ?? '')
    if (MARKERISH.test(out)) {
      gone.push('?')
      return null
    }
    return keys.length && !out.trim() ? null : out
  })
  const out = lines.includes(null) ? dropLines(lines).join('\n') : lines.join('\n')
  return [out, unique(gone)]
}

const IMAGE = /!\[[^\]]*\]\(\s*([^)\s]+)[^)]*\)/g
const IMAGE_LINE = /^!\[[^\]]*\]\(\s*([^)\s]+)[^)]*\)$/
const MARKER_LINE = /^\s*\[\[\[\s*IMG\s*:([^\]\n]*)\]\]\]\s*$/
const WORD = String.raw`[\p{L}\p{N}_]`
const REMOVE = new RegExp(`(?<!${WORD})(remove|delete|drop|usu[nń]${WORD}*|skasuj${WORD}*|wyrzu[cć]${WORD}*)(?!${WORD})`, 'iu')
const PICTURE = /(image|screenshot|picture|photo|figure|zdj[eę]|obraz|zrzut|grafik|screen)/i

function place(lines: string[], at: Map<number, string[]>): string[] {
  const out: string[] = []
  for (let pos = 0; pos <= lines.length; pos++) {
    const keys = at.get(pos)
    if (keys) {
      const before = out.at(-1) ?? ''
      const after = lines[pos] ?? ''
      keys.forEach((k, n) => {
        if (n || before.trim()) out.push('')
        out.push(`[[[IMG:${k}]]]`)
      })
      if (after.trim()) out.push('')
    }
    if (pos < lines.length) out.push(lines[pos])
  }
  return out
}

/** The old images a revised span must keep: (answer with markers, marker key -> image markdown). */
export function restore(answer: string, baselines: readonly string[], instruction: string): [string, Map<string, string>] {
  const extra = new Map<string, string>()
  if (REMOVE.test(instruction) && PICTURE.test(instruction)) return [answer, extra]
  const next = answer.split('\n')
  const kept = new Set(all(IMAGE, answer))
  const taken = new Set<string>()
  const at = new Map<number, string[]>()
  for (const base of new Set(baselines)) {
    const old = base.split('\n')
    for (const [tag, i1, i2, j1, j2] of opcodes(old, next)) {
      if (tag === 'equal') continue
      const lost = old.slice(i1, i2).flatMap((ln) => {
        const target = IMAGE_LINE.exec(ln.trim())?.[1]
        return target && !kept.has(target) ? [[target, ln.trim()]] : []
      })
      const free = next.slice(j1, j2).flatMap((ln) => {
        const k = MARKER_LINE.exec(ln)?.[1].trim()
        return k !== undefined && !taken.has(k) ? [k] : []
      })
      lost.forEach(([target, md], n) => {
        kept.add(target)
        if (n < free.length) {
          taken.add(free[n])
          extra.set(free[n], md)
          return
        }
        const k = `~kept-${String(extra.size)}`
        extra.set(k, md)
        at.set(j2, [...(at.get(j2) ?? []), k])
      })
    }
  }
  return [place(next, at).join('\n'), extra]
}
