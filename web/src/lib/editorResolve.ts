/**
 * Accept or reject pending hunks: the server applies it to the draft (proposalapi.py), so every tab
 * follows through the change feed. This tab then pulls the saved state at once. A 409 only means the
 * proposal moved on (Claude revised it, another tab resolved it): the pull shows what is left.
 */
import { api, StaleError } from './api'
import type { EditorCore } from './editorCore'
import { dropPending, type HunkPick, resolutions } from './editorState'

export async function resolveHunks(page: EditorCore, action: 'accept' | 'reject', which: HunkPick): Promise<void> {
  const jobs = resolutions(page.view.state, action, which)
  if (jobs.length === 0) return
  // A whole reject is an undo step here (kuhy 2026-12-19: reject all could not be undone): undo brings it back.
  const whole = action === 'reject' ? jobs.filter((j) => j.text === undefined).map((j) => j.id) : []
  if (whole.length > 0) page.view.dispatch({ effects: dropPending.of(whole) })
  await page.busy(async () => {
    for (const { id, rev, text } of jobs) {
      try {
        await (action === 'accept' ? api.accept(page.id, id, rev, text) : api.reject(page.id, id, rev, text))
      } catch (err) {
        if (!(err instanceof StaleError)) throw err
      }
    }
  })
  // The accepted text is a new edit for the undo walk (editorHistory.ts).
  if (action === 'accept') page.cursor = Number.POSITIVE_INFINITY
  await page.pull()
}
