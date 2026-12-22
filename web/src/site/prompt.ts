/**
 * The prompt the real tool sends (claude.py `Context.render` and its task lines, prompts.py) and the parser of
 * the answer. A visitor pastes it into a chatbot of their own; the CLI's `--json-schema` becomes a last section.
 */
import spec from './generated.json'

export const MAX_INTAKE_ROUNDS = 4

export interface Ctx {
  kind: string
  lang: string
  brief: string
  intake: { q: string; a: string }[]
  text: string
  subject?: string
  sel?: [number, number]
  instruction?: string
  previous?: string
  assets?: readonly string[]
}

export function render(c: Ctx): string {
  const qa = c.intake.map((i) => `Q: ${i.q}\nA: ${i.a}`).join('\n') || '(none)'
  const draft = c.sel
    ? `${c.text.slice(0, c.sel[0])}[[[SEL]]]${c.text.slice(c.sel[0], c.sel[1])}[[[/SEL]]]${c.text.slice(c.sel[1])}`
    : c.text
  const parts = [
    `Draft kind: ${c.kind}`,
    `Draft language tag: ${c.lang || '(detect from brief)'}`,
    `Brief:\n${c.brief}`,
    `Intake answers:\n${qa}`,
  ]
  if (c.kind === 'mail') parts.push(`Mail subject: ${c.subject ?? ''}`)
  const stored = (c.assets ?? []).map((n) => `![](assets/${n})`).join('\n')
  parts.push(`Stored images:\n${stored || '(none: write no image links)'}`)
  parts.push(`Current draft:\n${draft || '(none yet)'}`)
  if (c.previous) parts.push(`Your pending replacement for the marked span:\n${c.previous}`)
  if (c.instruction) parts.push(`Instruction:\n${c.instruction}`)
  return parts.join('\n\n')
}

export type Step = 'intake' | 'draft' | 'ask' | 'rewrite'

export function taskFor(step: Step, c: Ctx): string {
  if (step !== 'rewrite') return spec.tasks[step]
  if (c.previous) return c.instruction ? spec.tasks.reviseByComment : spec.tasks.reviseBetter
  return c.instruction ? spec.tasks.change : spec.tasks.rewrite
}

/** Everything in one message: the system prompt, `Task: ...` with the context, and the answer's JSON schema. */
export function fullPrompt(step: Step, c: Ctx): string {
  return [
    spec.system,
    `Task: ${taskFor(step, c)}\n\n${render(c)}`,
    `Reply with one JSON object matching this JSON schema, and nothing else:\n${JSON.stringify(spec.schemas[step])}`,
  ].join('\n\n')
}

export class ReplyError extends Error {}

/** The JSON object in a chatbot's reply: bare, fenced or with words around it. */
function replyObject(reply: string): Record<string, unknown> {
  const trimmed = reply.trim()
  const fenced = /```(?:json)?[ \t]*\n([\s\S]*)\n[ \t]*```/.exec(trimmed)?.[1]
  for (const s of [trimmed, fenced, trimmed.slice(trimmed.indexOf('{'), trimmed.lastIndexOf('}') + 1)]) {
    if (!s) continue
    try {
      const value: unknown = JSON.parse(s)
      if (value && typeof value === 'object' && !Array.isArray(value)) return value as Record<string, unknown>
    } catch {
      // The next spelling may parse.
    }
  }
  throw new ReplyError('no JSON object')
}

function str(o: Record<string, unknown>, key: string): string {
  const v = o[key]
  if (typeof v !== 'string') throw new ReplyError(`missing string ${key}`)
  return v
}

export const parse = {
  intake: (reply: string) => {
    const o = replyObject(reply)
    const q = o.questions
    if (!Array.isArray(q) || !q.every((v) => typeof v === 'string')) throw new ReplyError('questions')
    return { lang: str(o, 'lang'), questions: q }
  },
  draft: (reply: string) => {
    const o = replyObject(reply)
    return { text: str(o, 'text'), subject: str(o, 'subject') }
  },
  ask: (reply: string) => str(replyObject(reply), 'answer'),
  rewrite: (reply: string) => str(replyObject(reply), 'replacement'),
}
