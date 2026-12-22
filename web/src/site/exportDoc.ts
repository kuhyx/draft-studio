/** The page export.py prints: mailhtml.py's markdown blocks inside export.py's style sheet. */
import spec from './generated.json'

type ImgSrc = (ref: string) => string | null

const INLINE =
  /\\([\\`*_{}[\]()#+\-.!>])|`([^`\n]+)`|!\[([^\]\n]*)\]\(([^)\s]+)\)|\[([^\]\n]+)\]\(([^)\s]+)\)|\*\*(?=\S)(.+?)(?<=\S)\*\*|__(?=\S)(.+?)(?<=\S)__(?![\p{L}\p{N}_])|(?<![\p{L}\p{N}_*\\])\*(?=[^\s*])(.+?)(?<=[^\s*\\])\*(?![\p{L}\p{N}_*])|(?<![\p{L}\p{N}_\\])_(?=[^\s_])(.+?)(?<=[^\s_\\])_(?![\p{L}\p{N}_])/gu

const ENTITIES: Record<string, string> = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#x27;' }
export const escapeHtml = (s: string) => s.replace(/[&<>"']/g, (c) => ENTITIES[c])

function inline(src: string, images: ImgSrc): string {
  let out = ''
  let pos = 0
  for (const m of src.matchAll(INLINE)) {
    out += escapeHtml(src.slice(pos, m.index))
    pos = m.index + m[0].length
    const [, esc, code, alt, img, label, href, b1, b2, i1, i2] = m as unknown as (string | undefined)[]
    if (esc !== undefined) out += escapeHtml(esc)
    else if (code !== undefined) out += `<code>${escapeHtml(code)}</code>`
    else if (img !== undefined) {
      const url = images(img)
      out += url ? `<img src="${url}" alt="${escapeHtml(alt ?? '')}">` : ''
    } else if (href !== undefined) {
      const inner = inline(label ?? '', images)
      out += /^(?:https?:\/\/|mailto:)/i.test(href) ? `<a href="${escapeHtml(href)}">${inner}</a>` : inner
    } else {
      const bold = b1 ?? b2
      const tag = bold ? 'strong' : 'em'
      out += `<${tag}>${inline(bold ?? i1 ?? i2 ?? '', images)}</${tag}>`
    }
  }
  return out + escapeHtml(src.slice(pos))
}

function blocks(lines: string[], images: ImgSrc): string[] {
  const out: string[] = []
  const para: string[] = []
  const items: string[] = []
  let kind = ''
  const close = () => {
    if (para.length) out.push(`<p>${para.splice(0).join('<br>\n')}</p>`)
    if (items.length)
      out.push(`<${kind}>\n${items.splice(0).map((i) => `<li>${i}</li>`).join('\n')}\n</${kind}>`)
    kind = ''
  }
  const QUOTE = /^>[ ]?(.*)$/
  let i = 0
  while (i < lines.length) {
    const line = lines[i++]
    if (line.startsWith('```')) {
      close()
      const code: string[] = []
      while (i < lines.length && !lines[i].startsWith('```')) code.push(lines[i++])
      i++
      out.push(`<pre><code>${escapeHtml(code.join('\n'))}</code></pre>`)
    } else if (!line.trim()) close()
    else if (QUOTE.test(line)) {
      close()
      const quoted = [line.replace(QUOTE, '$1')]
      while (i < lines.length && QUOTE.test(lines[i])) quoted.push(lines[i++].replace(QUOTE, '$1'))
      out.push(`<blockquote>\n${blocks(quoted, images).join('\n')}\n</blockquote>`)
    } else {
      const heading = /^(#{1,6})\s+(.*)$/.exec(line)
      if (heading) {
        close()
        const level = String(heading[1].length)
        out.push(`<h${level}>${inline(heading[2], images)}</h${level}>`)
        continue
      }
      const bullet = /^[-*+]\s+(.*)$/.exec(line)
      const number = /^\d{1,9}[.)]\s+(.*)$/.exec(line)
      const body = bullet?.[1] ?? number?.[1]
      if (body) {
        const want = bullet ? 'ul' : 'ol'
        if (kind !== want) {
          close()
          kind = want
        }
        items.push(inline(body, images))
        continue
      }
      if (items.length) close()
      para.push(inline(line, images))
    }
  }
  close()
  return out
}

export function titleOf(subject: string, text: string): string {
  if (subject.trim()) return subject.trim()
  const plain = /!\[[^\]\n]*\]\([^)\s]+\)|\[([^\]\n]+)\]\([^)\s]+\)|[*_`]+/g
  for (const line of text.split('\n')) {
    const t = line.replace(/^#+/, '').trim().replace(plain, (_, words: string | undefined) => words ?? '').trim()
    if (t) return t
  }
  return ''
}

export function exportDocument(title: string, lang: string, markdown: string, images: ImgSrc): string {
  const body = blocks(markdown.split('\n'), images).join('\n')
  return (
    '<!doctype html>\n' +
    `<html lang="${escapeHtml(lang || 'und')}">\n<head>\n<meta charset="utf-8">\n` +
    `<title>${escapeHtml(title)}</title>\n<style>${spec.css}</style>\n</head>\n<body>\n${body}\n</body>\n</html>\n`
  )
}
