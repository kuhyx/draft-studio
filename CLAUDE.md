# draft-studio

Loopback web editor where kuhy and Claude write text drafts together.
Python stdlib server (`draft_studio/`) serves the Astro + CodeMirror 6 pages
(`web/`) on 127.0.0.1:8794 and runs `claude -p` headless on kuhy's
subscription (never the API, never `--bare`).

## Rules

- User data never enters this public repo. Drafts, history, Gmail state live in
  `~/.local/share/draft-studio` (`$DRAFT_STUDIO_DATA` in tests).
  `scripts/guard_no_drafts.sh` (pre-commit) blocks even `git add -f`.
- Ownership: Claude only proposes replacements for a selected span, shown as a
  word diff; nothing changes until kuhy accepts. kuhy's edits always win; an
  edit inside a pending span drops the proposal (stale), no merge. Many
  proposals may be pending (spans never overlap; an answer overlapping another
  one is dropped). A request on a selection touching pending proposals revises
  them: the span widens to the union and Claude gets its old replacement
  (`previous` in `/propose`); a revision of a proposal kuhy rejected is dropped.
  No silent drops: both drops pulse a cross on the span (`web/src/lib/signals.ts`).
  No drop is final either (kuhy 2026-12-19: select all + backspace and reject all lost every
  proposal): undo brings back what a step dropped, a whole reject is an undo step
  (`editorState.ts` `pendingHistory`), and the next save carries `revive`/`drop` so the server
  keeps them (`proposals.py` `revived`/`dropped`; E2E `tests/e2e/test_undo_proposals.py`).
- No fake images (kuhy: "fake images are worse than no image at all"): `api.py`
  strips from Claude's answer every image link the draft does not hold
  (`draft_studio/links.py` `strip_invented`), keeps the rest of the text, logs
  the cut links (`stripped`), and the span pulses an image-off glyph. Links
  already in kuhy's span, `previous`, brief or answers stay (remote ones too);
  Claude may only add links to stored assets. A proposal never loses an image of its span
  (`draft_studio/keepimg.py`: kept unless a new shot of that step exists or the instruction asks to
  remove images; kuhy 2026-11-27: the old shots vanished with the failed new ones). Claude's own screenshots (`captures` in
  its answer, `draft_studio/shots.py`) are taken by the server before kuhy sees
  the answer: only URLs written in kuhy's text, a failed one drops its line,
  one waiting on a permission or login holds the answer (`held.py`, shapes in
  `docs/claude-shots.md`); the editor keeps its span tracked, polls
  (`web/src/lib/held.ts`, `editorHeld.ts`) and lands the release once; kuhy allows, denies (the image still lands), logs in
  or retries from the permission card (`editorCard.ts`, `permCard.ts`, `heldSpans.ts`; E2E
  `tests/e2e/test_permcard*.py`, fake login window). A proposal none of whose screenshots could be taken is never released as text-only
  (kuhy 2026-11-27: "it suggested edits but the images stayed the same"): it stays held with
  `failed` (key + reason rows, image-off span glyph, retry and dismiss; `shotout.py` `failed`,
  E2E `tests/e2e/test_failed_hold.py`); some missing lands marked partial (`missing` on the proposal,
  image-off glyph at its end). A walk that fails at step N keeps the shots taken before N
  (kuhy 2026-11-27: the login-page shot was failed with the click after it): the error reply carries them
  (`shots`, `capture/service.py` `_taken`), `shots.py` `settle` keeps them done through Claude's fix runs
  and only the later slots fail; none taken still holds as failed (`tests/test_shots_keep.py`). A link the stripper cannot cut
  drops the whole answer. kuhy may save any link, but approval (and so Gmail
  and PDF) refuses a missing asset with `missing-asset`, and the editor draws a red frame.
- Many places, one view (kuhy, 2026-11-27: "it should show in all of them a consistent
  view"): the server's saved state is the truth. Every editor save carries `base` (the
  version its text grew from); an older base gets 409 with the current state and the tab
  rebases its unsaved edits on it (`web/src/lib/sync.ts`, CodeMirror ChangeSet mapping:
  both tabs' edits stay, your typing never takes Claude's tint) and saves again. A save
  without `base` (scripts, `post_draft.py`) stays last-write-wins. Every meta write bumps
  the change feed (`storebase._put_meta` -> `feed.py`, SSE `GET /api/events`); one tab per
  browser holds the stream (Web Lock) and passes ids on over a BroadcastChannel
  (`feed.ts`): a stream per tab would take all six HTTP/1.1 connections and starve
  autosave (E2E `tests/e2e/test_multitab.py`). A remote edit inside a pending proposal
  drops it like kuhy's own and pulses the cross (`editorRemote.ts`). Offline: a failed
  save keeps the edits in the tab and retries every 2 s through the same rebase.
  Proposals, held answers and permission cards are server state too (part 2): pending proposals live in
  `drafts/<id>/proposals.json` (`proposals.py`, UTF-16 spans mapped through every text save, an edit in a
  span drops it as `gone: stale`), come with the draft state (`proposals`, `gone`), and are accepted or
  rejected by `POST /api/drafts/<id>/proposals/<pid>/accept|reject` (`proposalapi.py`, `rev`-checked, 409 with
  the state); the answer lands server-side when released, so a held answer lands once whichever tab polls. The held view's `from`/`to` are mapped through every edit since the ask (`shotout.py` `moved_span`, same mapping as the landing), so a tab that did not ask or was reloaded draws the current span (`tests/test_held_span.py`).
  A held-record change bumps the feed (`held.py`), and a tab refreshes state and held list on every event
  (`editorPage.ts` `refresh`). E2E `tests/e2e/test_multitab_proposals.py` (two tabs, a real server restart).
  Unsaved edits (text, Claude ranges, to, subject) also live in IndexedDB (`web/src/lib/unsaved.ts`,
  `editorKeep.ts`; one record per draft and tab, written on every edit, dropped when the server
  acknowledges). A reopened draft takes the records of every tab that is gone (Web Lock
  `draft-studio-tab-<id>`), oldest first, and merges each under the page's text with the 409
  rebase; a save that was in flight when the tab died and landed is not replayed (`baseOf` checks
  the history). A service worker (`web/public/sw.js`, stamped with the build id by `files.py`,
  `worker.ts` reloads pages on a new one) keeps pages and static files, never `/api/`, so a
  reload with the server dead opens on the record's saved state. E2E `tests/e2e/test_unsaved.py`.
- Visible chrome is icon-only; screen-reader labels and errors live in
  `locales/<tag>.json` (one file per language, may set `"dir": "rtl"`).
  Exception kuhy asked for (2026-11-20): the `<ds-tip>` bubble
  (`web/src/lib/tooltip.ts`) shows a short `tips` word on hover, focus and
  long-press, plus a demo for ask/rewrite/change/accept/reject. The same bubble pops the
  status error's `errors` sentence for 6 s when it happens (2026-12-18: a lone red icon was missed;
  `status.ts` `ds-error` event), and a failed ask/rewrite pulses an alert glyph on its span. Every locale
  keeps the same `tips` keys (`tests/test_locales.py`); do not strip them.
- Gmail: only draft tools are allowed (`draft_studio/gmail.py`); never send.
- Screenshot capture (`draft_studio/capture/`) only reads pages: clicks named elements, types only
  in a granted `type` step (never a password), never submits, fails every non-GET before it is sent;
  each refusal is a permission request kuhy grants or denies; never widen `policy.py` or `guard.py`.
  Full rules (settling, login window, login page shots, already-switched state): `docs/capture-rules.md`.

## Flutter package (`flutter/`, kuhy 2026-12-25: draft inside his other apps, "so i do not have to switch contexts")

- An app shows `DraftStudioView(seed: DraftSeed(key: '<app>/<draft>', text: …), link: …)` as the body of a page. The key names the draft: the first `POST /api/open` creates it from the seed, later the server's text wins. First user: `~/src/phd-roadmap-app` (`lib/src/ui/draft_page.dart`).
- Links: `RelayLink.to(config)` on the phone (one per app; sealed calls through kuhy's Firebase to the unit `draft-studio-phone-bridge`, installed by `scripts/install.sh`), `DirectLink(client)` on this PC.
- `lib/src/`: `edits.dart` (UTF-16 spans, joining two texts), `working_copy.dart` (the text on the device, undo, works offline), `draft_session.dart` (save, 409 join, Claude's jobs), `draft_editor.dart` (the screen), `draft_list_view.dart` (all drafts), `held_answers.dart` (permissions and logins Claude waits for), `whatsapp.dart` (port of `web/src/lib/whatsapp.ts`: change both). The ownership rules above hold here too.
- It does all that the web page does. A new feature of the page goes into the package too. `DraftListView(link: …)` shows all drafts. The relay drops response headers but the type, so the phone names a PDF itself.
- Tests cover 100% of the lines (his demand; `scripts/nightly.sh` checks). `DraftEditor` syncs every 15 s, so a test ends with `pumpWidget(SizedBox())`, and `pumpAndSettle` hangs while Claude works.
- Release: raise `version` in `flutter/pubspec.yaml`, tag `draft_studio-v<version>`, then change `ref` in the apps.

## Commands

- run: `DRAFT_STUDIO_CLAUDE=fake DRAFT_STUDIO_GMAIL=fake python3 -m draft_studio --port 8795` (live service: `systemctl --user status draft-studio`, http://127.0.0.1:8794/)
- install deps: `python3 -m venv .venv && .venv/bin/pip install -e '.[dev]' && (cd web && pnpm install)`
- test: `python3 -m pytest -q --cov && (cd web && pnpm coverage)`
- nightly: `scripts/nightly.sh`
- flutter package: `cd flutter && flutter analyze && flutter test --coverage test/*_test.dart`
- test-changed: `scripts/test_changed.sh`
- e2e: `bash scripts/build.sh && .venv/bin/pytest -q -m e2e tests/e2e` (fake Claude + fake Gmail, headless chromium; `-n 4` runs the whole dir in ~45 s: a module's tests are a script, so addopts `--dist loadfile` keeps each file on one worker and `tests/e2e/order.py` keeps source order)
- capture-live: `.venv/bin/pytest -q -m chromium -n 4 tests/capture_live` (screenshot capture on real headless chromium against a loopback test site; API in `draft_studio/capture/__init__.py`; `-n 4` overlaps the quiet-period waits: ~20 s instead of ~46 s)
- capture login (kuhy, once per site): `python3 -m draft_studio.capture login <url>`
- live smoke (real claude -p): `python3 scripts/live_smoke.py`
- live shots check (real claude -p, asked like kuhy, plans his cyber_Folks walkthrough; `shoot` runs it on headless chromium against the loopback mimic and grants the one impersonation; run `ask` 2+ times, LLM variance): `.venv/bin/python scripts/live_shots_check.py ask <out.json> && .venv/bin/python scripts/live_shots_check.py shoot <out.json>`
- live Gmail check (real connector, scratch server per script header): `python3 scripts/gmail_live_check.py setup --to <own address>`, then `press <id>` / `refused <id>`
- lint: n/a: dropped (kuhy, 2026-11-27)
- build: `bash scripts/build.sh`
- coverage: n/a: dropped (kuhy, 2026-11-27)
- coverage-gaps: n/a: dropped (kuhy, 2026-11-27)
- deploy: `bash ~/src/draft-studio/scripts/deploy.sh` (pulls, builds into `web/dist.<build>`, swaps the `web/dist` symlink, restarts at once, checks `/version`; about 6 s with a warm pnpm store; safe at any time, see Deploy model)
- restart under load (real systemd --user, throwaway instance; one test per call, each under 60 s): `python3 -m pytest -q -m deploy tests/deploy_live/test_login_live.py` (also `test_restart_live.py`)

## Deploy model

- Live runs from: `~/src/draft-studio` (unit `draft-studio.service`, :8794), pages from the `web/dist` symlink (a staged `web/dist.<build>`), data in `~/.local/share/draft-studio`.
- `web/dist` is never missing: a normal run renames a new link over it; the first run on a clone where it is still a real directory trades dir and link in one step (`mv -T --exchange`) and parks the old dir as `dist.legacy`. Prune keeps the 2 newest builds (`dist.legacy` counts, oldest) plus the live one; redeploying the live build stages under a fresh name. Check: `tests/deploy_live/test_first_run_live.py` (a `mv`/`rm` shim logs whether `web/dist` resolves after each call).
- Deploy command: `bash ~/src/draft-studio/scripts/deploy.sh`. It restarts the unit at once and never waits for work in flight (kuhy, 2026-11-27: "deploy at ANY TIME and it does not break any work in progress").
- Restart effects, the login window unit, grant/deny jobs, never-stuck boot and retries: `docs/deploy-restart.md`.
