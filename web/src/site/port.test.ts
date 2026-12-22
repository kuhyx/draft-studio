import { describe, expect, it } from 'vitest'
import cases from './cases.json'
import cases from './cases.json'
import spec from './generated.json'
import { restore, stripInvented, substitute } from './links'
import { parse, render, taskFor, type Ctx } from './prompt'
import { remap, type Pending } from './proposals'

describe('the browser port matches the Python', () => {
  it('renders the context', () => {
    for (const { out, ...ctx } of cases.render) expect(render(ctx as unknown as Ctx)).toBe(out)
  })
  it('strips invented links, cuts markers, keeps old images', () => {
    for (const c of cases.strip) expect(stripInvented(c.text, c.stored, c.own)).toEqual(c.out)
    for (const c of cases.markers) expect(substitute(c.text, new Map())).toEqual(c.out)
    for (const c of cases.keep) {
      const [text, extra] = restore(c.answer, c.baselines, c.instruction)
      expect([text, Object.fromEntries(extra)]).toEqual(c.out)
    }
  })
  it('carries pending spans through an edit', () => {
    for (const c of cases.remap) expect(remap(c.data as unknown as Pending, c.old, c.new)).toEqual(c.out)
  })
  it('picks the rewrite task and reads a pasted reply', () => {
    const ctx: Ctx = { kind: 'text', lang: 'en', brief: '', intake: [], text: 't' }
    expect(taskFor('rewrite', { ...ctx, previous: 'p' })).toBe(spec.tasks.reviseBetter)
    expect(parse.rewrite('Sure!\n```json\n{"replacement": "a `b` }", "captures": []}\n```')).toBe('a `b` }')
    expect(() => parse.ask('no json here')).toThrow()
  })
})
