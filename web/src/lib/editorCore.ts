/**
 * Editor page core: the CodeMirror view, the mail fields and the autosave loop
 * every part of the page shares (bar, history, intake). Members are public so
 * the parts in editorBar.ts and editorHistory.ts can drive the same state.
 */
import { ChangeSet } from '@codemirror/state'
import type { EditorView, ViewUpdate } from '@codemirror/view'
import { api, ApiError, type Author, type DraftState, StaleError } from './api'
import { inWork } from './approve'
import { $, type Hold, type Pending } from './editorDom'
import { applyRemote, showProposals } from './editorRemote'
import { authorship, dropPending, loadDoc, proposalsOf, remoteEdit, replacementOf, revivePending, serverLoad } from './editorState'
import { createEditor, type SelectionAction } from './editorView'
import type { HunkPick } from './editorState'
import { setStatus } from './status'
import { mapSpans, snapshotOf } from './editorKeep'
import type { Keeper } from './unsaved'

export { $, type Hold, type Pending }
export abstract class EditorCore {
  readonly view: EditorView
  private timer: ReturnType<typeof setTimeout> | undefined
  dirty = false
  private saving: Promise<void> = Promise.resolve()
  /** A save is on the wire: its changes are neither in `base` nor in `local`. */
  flying = false
  sent = '' // the text of the save on the wire: a closed tab may have landed it (unsaved.ts `baseOf`)
  /** The saved state this tab's text grew from (what a save sends as `base`). */
  base: { version: number; text: string }
  /** Unsaved changes on top of `base.text` (composed per transaction). */
  local: ChangeSet
  private inFlight = 0
  /** Saved version the undo walk stands on; +Infinity once the text moved on. */
  cursor: number
  readonly pending = new Set<Pending>()
  /** Proposals an undo brought back / a redo dropped again here: the next save tells the server. */
  revive = new Set<number>()
  drop = new Set<number>()
  /** Answers the server holds, by held id; the status stays busy while any is held. */
  readonly holds = new Map<string, Hold>()
  /**
   * The editor shows the draft's text. Page-local on purpose: an autosave reply
   * may already say "editing" for a held first draft this page has not loaded.
   */
  docLoaded: boolean
  /** Insert points of uploads in flight, mapped through edits made meanwhile. */
  readonly drops = new Set<{ pos: number }>()
  toAuthor: Author
  subjectAuthor: Author
  readonly to = $<HTMLInputElement>('#to')
  readonly subject = $<HTMLInputElement>('#subject')
  readonly lang = $<HTMLInputElement>('#lang')

  constructor(
    readonly id: string,
    public state: DraftState,
    readonly status: HTMLElement,
    readonly keeper: Keeper,
  ) {
    this.cursor = state.meta.version
    this.base = { version: state.meta.version, text: state.text }
    this.local = ChangeSet.empty(state.text.length)
    this.docLoaded = inWork(state.meta.phase)
    this.toAuthor = state.meta.toAuthor
    this.subjectAuthor = state.meta.subjectAuthor
    this.view = createEditor(
      $('#editor'),
      {
        onUpdate: (u) => { this.onUpdate(u); },
        onAction: (a, f, t, i) => void this.onAction(a, f, t, i),
        onImages: (files, pos, how) => void this.addImages(files, pos, how),
        onResolve: (a, w) => void this.onResolve(a, w),
      },
      state.meta.lang,
      id,
    )
    this.view.dispatch(loadDoc(this.view.state, state.text, state.claude, false))
    this.syncProposals(state)
    this.dirty = false
    this.keep()
  }

  protected abstract onAction(action: SelectionAction, from: number, to: number, instruction: string): Promise<void>
  /** Accept or reject pending hunks: the server applies it (editorResolve.ts). */
  protected abstract onResolve(action: 'accept' | 'reject', which: HunkPick): Promise<void>
  protected abstract addImages(files: File[], pos: number, how: 'paste' | 'drop'): Promise<void>
  /** Repaint whatever shows server state (the bar's approve and export buttons). */
  protected abstract paintState(s: DraftState): void
  /** Repaint what another tab moved since `prev` (intake, asks, a first draft); never steals focus. */
  protected abstract remote(s: DraftState, prev: DraftState): void

  text(): string {
    return this.view.state.doc.toString()
  }

  paintAuthors(): void {
    this.to.dataset.author = this.toAuthor
    this.subject.dataset.author = this.subjectAuthor
  }

  // -- autosave -----------------------------------------------------------
  private onUpdate(u: ViewUpdate): void {
    for (const tr of u.transactions) {
      if (tr.annotation(serverLoad)) this.rebased(this.state.meta.version, tr.newDoc.toString(), ChangeSet.empty(tr.newDoc.length))
      else if (!tr.annotation(remoteEdit)) this.local = this.local.compose(tr.changes)
    }
    this.noteRevivals(u)
    // Another tab's text maps pending spans (its edit there makes them stale) but is not unsaved here.
    const remote = u.transactions.some((t) => t.annotation(remoteEdit))
    if (u.docChanged) {
      mapSpans(u.changes, this.pending, this.drops)
      if (u.transactions.some((t) => t.isUserEvent('input') || t.isUserEvent('delete') || t.isUserEvent('claude'))) {
        this.cursor = Number.POSITIVE_INFINITY
      }
    }
    const moved = this.revive.size + this.drop.size > 0
    if (!remote && (u.docChanged || moved || u.startState.field(authorship) !== u.state.field(authorship))) this.schedule()
  }

  private move(id: number, from: Set<number>, to: Set<number>): void {
    from.delete(id)
    to.add(id)
  }

  /** An undo/redo step that brought proposals back or dropped them (editorState.ts `pendingHistory`). */
  private noteRevivals(u: ViewUpdate): void {
    for (const tr of u.transactions) {
      if (!tr.effects.some((e) => e.is(revivePending) || e.is(dropPending))) continue
      const before = new Set(proposalsOf(tr.startState).map((p) => p.id))
      const after = new Set(proposalsOf(tr.state).map((p) => p.id))
      for (const id of after) if (!before.has(id)) this.move(id, this.drop, this.revive)
      for (const id of before) if (!after.has(id)) this.move(id, this.revive, this.drop)
    }
  }

  schedule(): void {
    this.dirty = true
    this.idleStatus()
    this.keep()
    clearTimeout(this.timer)
    this.timer = setTimeout(() => void this.flush(), 400)
  }

  /** Mirror what the server has not acknowledged into IndexedDB (unsaved.ts): the page may close first. */
  keep(): void {
    this.keeper.write(snapshotOf(this))
  }

  async flush(): Promise<void> {
    clearTimeout(this.timer)
    await this.saving
    if (!this.dirty) return
    this.dirty = false
    // Before the first draft the editor is empty: a field edit then must not save that
    // empty text over a draft the server writes meanwhile (a held first draft).
    const body = this.docLoaded
      ? { text: this.text(), claude: this.view.state.field(authorship).ranges, base: this.base.version }
      : {}
    const sent = this.local
    const state = this.view.state
    const revive = proposalsOf(state)
      .filter((p) => this.revive.has(p.id))
      .map((p) => ({ id: p.id, rev: p.rev, from: p.from, to: p.to, replacement: replacementOf(state, p), missing: p.missing }))
    const drop = [...this.drop]
    this.revive = new Set()
    this.drop = new Set()
    this.local = ChangeSet.empty(this.view.state.doc.length)
    this.flying = true
    this.sent = this.text()
    this.keep()
    const patch = {
      ...body,
      ...(this.docLoaded && revive.length > 0 ? { revive } : {}),
      ...(this.docLoaded && drop.length > 0 ? { drop } : {}),
      to: this.to.value,
      subject: this.subject.value,
      toAuthor: this.toAuthor,
      subjectAuthor: this.subjectAuthor,
      lang: this.lang.value.trim(),
    }
    this.saving = api
      .save(this.id, patch)
      .then((s) => {
        this.flying = false
        this.setState(s)
        if (this.docLoaded) this.base = { version: s.meta.version, text: s.text }
        this.syncProposals(s)
        if (this.cursor === Number.POSITIVE_INFINITY) this.cursor = s.meta.version
        this.keep()
        if (!this.dirty) this.idleStatus()
      })
      .catch((err: unknown) => {
        this.flying = false
        this.local = sent.compose(this.local)
        for (const p of revive) if (!this.drop.has(p.id)) this.revive.add(p.id)
        for (const id of drop) if (!this.revive.has(id)) this.drop.add(id)
        this.dirty = true
        // Another tab saved first: take its state under these edits and save again.
        if (err instanceof StaleError) this.rebase(err.state)
        else this.fail(err)
        // Server unreachable: the edits stay here and go out once it answers again.
        if (err instanceof ApiError && err.code === 'offline') this.timer = setTimeout(() => void this.flush(), 2000)
      })
    await this.saving
  }

  /** Fetch the saved state after another tab changed it (feed.ts); never while a save flies. */
  async pull(): Promise<void> {
    await this.saving
    const s = await api.get(this.id).catch(() => null)
    if (!s || this.flying || s.meta.version < this.base.version) return
    const prev = this.state
    if (this.docLoaded && s.meta.version > this.base.version) this.rebase(s)
    else {
      this.setState(s)
      this.syncProposals(s)
    }
    this.remote(s, prev)
    if (this.dirty) this.schedule()
  }

  /** Put the newer saved state `s` under this tab's unsaved edits; nothing of either is lost. */
  rebase(s: DraftState): void {
    const local = applyRemote(this.view, this.base.text, this.local, s)
    const before = this.state.meta
    // A field you did not touch since the last state follows the other tab.
    if (this.to.value === before.to) [this.to.value, this.toAuthor] = [s.meta.to, s.meta.toAuthor]
    if (this.subject.value === before.subject) [this.subject.value, this.subjectAuthor] = [s.meta.subject, s.meta.subjectAuthor]
    if (this.lang.value.trim() === before.lang) this.lang.value = s.meta.lang
    this.paintAuthors()
    this.setState(s)
    this.rebased(s.meta.version, s.text, local)
    this.syncProposals(s)
    this.keep()
    if (!local.empty || this.to.value !== s.meta.to || this.subject.value !== s.meta.subject) this.schedule()
  }

  /** Show the server's pending proposals (state `s`) on this doc: only while this tab grew from `s` (editorRemote.ts). */
  syncProposals(s: DraftState): void {
    // An undone drop not saved yet would vanish again under the server's older list: wait for its save.
    if (this.revive.size + this.drop.size > 0) return
    if (this.docLoaded && this.base.version === s.meta.version) showProposals(this.view, s.proposals, this.local)
  }

  private rebased(version: number, text: string, local: ChangeSet): void {
    this.base = { version, text }
    this.local = local
  }

  /** Every server state repaints the bar: an edit there may have dropped the approval. */
  setState(s: DraftState): void {
    this.state = s
    this.paintState(s)
  }

  /** The resting status: busy while an answer is held, else unsaved or saved. */
  idleStatus(): void {
    // A failed hold (no screenshot taken) waits for kuhy's retry or dismissal, not for the server: no spinner.
    const working = [...this.holds.values()].some((h) => h.held.failed.length === 0)
    setStatus(this.status, working ? 'busy' : this.dirty ? 'unsaved' : 'saved')
    if (this.holds.size > 0) document.body.dataset.held = String(this.holds.size)
    else delete document.body.dataset.held
  }

  fail(err: unknown): void {
    setStatus(this.status, 'error', err instanceof ApiError ? err.code : 'server')
  }

  /** Run a server call; several may be in flight, and the page stays busy until the last one ends. */
  async busy<T>(work: () => Promise<T>): Promise<T | undefined> {
    this.inFlight += 1
    setStatus(this.status, 'busy')
    document.body.dataset.busy = '1'
    try {
      const out = await work()
      if (this.inFlight === 1) this.idleStatus()
      return out
    } catch (err) {
      this.fail(err)
      return undefined
    } finally {
      this.inFlight -= 1
      if (this.inFlight === 0) delete document.body.dataset.busy
    }
  }
}
