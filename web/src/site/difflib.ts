/** Python's difflib.SequenceMatcher(autojunk=False).get_opcodes, for the two ports that need the same cuts. */
export type Opcode = [tag: 'equal' | 'replace' | 'delete' | 'insert', i1: number, i2: number, j1: number, j2: number]

export function opcodes(a: readonly string[], b: readonly string[]): Opcode[] {
  const b2j = new Map<string, number[]>()
  b.forEach((x, j) => {
    const at = b2j.get(x)
    if (at) at.push(j)
    else b2j.set(x, [j])
  })
  const longest = (alo: number, ahi: number, blo: number, bhi: number): [number, number, number] => {
    let [bi, bj, size] = [alo, blo, 0]
    let lengths = new Map<number, number>()
    for (let i = alo; i < ahi; i++) {
      const next = new Map<number, number>()
      for (const j of b2j.get(a[i]) ?? []) {
        if (j < blo) continue
        if (j >= bhi) break
        const k = (lengths.get(j - 1) ?? 0) + 1
        next.set(j, k)
        if (k > size) [bi, bj, size] = [i - k + 1, j - k + 1, k]
      }
      lengths = next
    }
    return [bi, bj, size]
  }
  const blocks: [number, number, number][] = []
  const queue: [number, number, number, number][] = [[0, a.length, 0, b.length]]
  for (let range = queue.pop(); range; range = queue.pop()) {
    const [alo, ahi, blo, bhi] = range
    const [i, j, k] = longest(alo, ahi, blo, bhi)
    if (!k) continue
    blocks.push([i, j, k])
    if (alo < i && blo < j) queue.push([alo, i, blo, j])
    if (i + k < ahi && j + k < bhi) queue.push([i + k, ahi, j + k, bhi])
  }
  blocks.sort((x, y) => x[0] - y[0] || x[1] - y[1])
  blocks.push([a.length, b.length, 0])
  const out: Opcode[] = []
  let [i, j] = [0, 0]
  for (const [ai, bj, size] of blocks) {
    const tag = i < ai && j < bj ? 'replace' : i < ai ? 'delete' : j < bj ? 'insert' : null
    if (tag) out.push([tag, i, ai, j, bj])
    ;[i, j] = [ai + size, bj + size]
    const last = out.at(-1)
    if (size && last?.[0] === 'equal' && last[2] === ai) [last[2], last[4]] = [i, j]
    else if (size) out.push(['equal', ai, i, bj, j])
  }
  return out
}
