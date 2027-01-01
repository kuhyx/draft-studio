# draft-studio

Loopback web editor where kuhy and Claude write text drafts together.
Dart server (`server/`) serves the Flutter web page (`app/`, on the logic of
`flutter/`) on 127.0.0.1:8794 and runs `claude -p` headless on kuhy's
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
  No silent drops: both drops pulse a cross on the span (`flutter/lib/src/signals.dart`).
  No drop is final either (kuhy 2026-12-19: select all + backspace and reject all lost every
  proposal): undo brings back what a step dropped, a whole reject is an undo step
  (`flutter/lib/src/working_copy.dart`), and the next save carries `revive`/`drop` so the server
  keeps them (`server/lib/src/proposals.dart` `revived`/`dropped`).
- No fake images (kuhy: "fake images are worse than no image at all"): `api.dart`
  strips from Claude's answer every image link the draft does not hold
  (`server/lib/src/links.dart` `stripInvented`), keeps the rest of the text, logs
  the cut links (`stripped`), and the span pulses an image-off glyph. Links
  already in kuhy's span, `previous`, brief or answers stay (remote ones too);
  Claude may only add links to stored assets. A proposal never loses an image of its span
  (`keepimg.dart`: kept unless a new shot of that step exists or the instruction asks to
  remove images; kuhy 2026-11-27: the old shots vanished with the failed new ones). Claude's own screenshots (`captures` in
  its answer, `shots.dart`) are taken by the server before kuhy sees
  the answer: only URLs written in kuhy's text, a failed one drops its line,
  one waiting on a permission or login holds the answer (`held.dart`, shapes in
  `docs/claude-shots.md`); the editor keeps its span tracked, polls
  (`flutter/lib/src/held_answers.dart`, `app/lib/src/desk.dart`) and lands the release once; kuhy allows, denies (the image still lands), logs in
  or retries from the permission card (`app/lib/src/held_cards.dart`, `held_marks.dart`). A proposal none of whose screenshots could be taken is never released as text-only
  (kuhy 2026-11-27: "it suggested edits but the images stayed the same"): it stays held with
  `failed` (key + reason rows, image-off span glyph, retry and dismiss; `shotout.dart` `failed`,
  `server/test/shots_failed_test.dart`); some missing lands marked partial (`missing` on the proposal,
  image-off glyph at its end). A walk that fails at step N keeps the shots taken before N
  (kuhy 2026-11-27: the login-page shot was failed with the click after it): the error reply carries them
  (`shots`, `capture/service.dart` `_taken`), `shots.dart` `settle` keeps them done through Claude's fix runs
  and only the later slots fail; none taken still holds as failed (`server/test/held_edges_test.dart`). A link the stripper cannot cut
  drops the whole answer. kuhy may save any link, but approval (and so Gmail
  and PDF) refuses a missing asset with `missing-asset`, and the editor draws a red frame.
- Many places, one view (kuhy, 2026-11-27: "it should show in all of them a consistent
  view"): the server's saved state is the truth. Every editor save carries `base` (the
  version its text grew from); an older base gets 409 with the current state and the tab
  rebases its unsaved edits on it (`flutter/lib/src/draft_session.dart`, `working_copy.dart`:
  both tabs' edits stay, your typing never takes Claude's tint) and saves again. A save
  without `base` (scripts) stays last-write-wins. Every meta write bumps
  the change feed (`storebase.dart` `putMeta` -> `feed.dart`, SSE `GET /api/events`); one tab per
  browser holds the stream (Web Lock) and passes ids on over a BroadcastChannel
  (`app/lib/src/live.dart`): a stream per tab would take all six HTTP/1.1 connections and starve
  autosave. A remote edit inside a pending proposal
  drops it like kuhy's own and pulses the cross (`signals.dart` `dropped`). Offline: a failed
  save keeps the edits in the tab and retries every 2 s through the same rebase.
  Proposals, held answers and permission cards are server state too (part 2): pending proposals live in
  `drafts/<id>/proposals.json` (`proposals.dart`, UTF-16 spans mapped through every text save, an edit in a
  span drops it as `gone: stale`), come with the draft state (`proposals`, `gone`), and are accepted or
  rejected by `POST /api/drafts/<id>/proposals/<pid>/accept|reject` (`proposalapi.dart`, `rev`-checked, 409 with
  the state); the answer lands server-side when released, so a held answer lands once whichever tab polls. The held view's `from`/`to` are mapped through every edit since the ask (`shotout.dart` `movedSpan`, same mapping as the landing), so a tab that did not ask or was reloaded draws the current span (`server/test/held_span_test.dart`).
  A held-record change bumps the feed (`held.dart`), and a tab refreshes state and held list on every event
  (`desk.dart`).
  Unsaved edits (text, Claude ranges, to, subject) also live in localStorage (`app/lib/src/tab_copies.dart`; one record per draft and tab, written on every edit, dropped when the server
  acknowledges). A reopened draft takes the records of every tab that is gone (Web Lock
  `draft-studio-tab-<id>`), oldest first, and merges each under the page's text with the 409
  rebase; a save that was in flight when the tab died and landed is not replayed (`session_saved.dart`
  `_replay` checks the history). A service worker (`app/web/sw.js`, stamped with the build id by
  `files.dart`; `build_watch.dart` reloads pages on a new one) keeps pages and static files, never `/api/`, so a
  reload with the server dead opens on the record's saved state.
- Visible chrome is icon-only; screen-reader labels and errors live in
  `locales/<tag>.json` (one file per language, may set `"dir": "rtl"`).
  Exception kuhy asked for (2026-11-20): the tip bubble
  (`app/lib/src/tips.dart`) shows a short `tips` word on hover, focus and
  long-press, plus a demo for ask/rewrite/change/accept/reject. The same bubble pops the
  status error's `errors` sentence for 6 s when it happens (2026-12-18: a lone red icon was missed;
  `status.dart`), and a failed ask/rewrite pulses an alert glyph on its span. Every locale
  keeps the same `tips` keys (`server/test/locales_test.dart`); do not strip them.
- Gmail: only draft tools are allowed (`server/lib/src/gmail.dart`); never send.
- Screenshot capture (`server/lib/src/capture/`) only reads pages: clicks named elements, types only
  in a granted `type` step (never a password), never submits, fails every non-GET before it is sent;
  each refusal is a permission request kuhy grants or denies; never widen `policy.dart` or `guard.dart`.
  Full rules (settling, login window, login page shots, already-switched state): `docs/capture-rules.md`.

## Flutter package (`flutter/`, kuhy 2026-12-25: draft inside his other apps, "so i do not have to switch contexts")

- An app shows `DraftStudioView(seed: DraftSeed(key: '<app>/<draft>', text: …), link: …)` as the body of a page. The key names the draft: the first `POST /api/open` creates it from the seed, later the server's text wins. First user: `~/src/phd-roadmap-app` (`lib/src/ui/draft_page.dart`).
- Links: `RelayLink.to(config)` on the phone (one per app; sealed calls through kuhy's Firebase to the unit `draft-studio-phone-bridge`, installed by `scripts/install.sh`), `DirectLink(client)` on this PC.
- `lib/src/`: `edits.dart` (UTF-16 spans, joining two texts), `working_copy.dart` (the text on the device, undo, works offline), `draft_session.dart` (save, 409 join, Claude's jobs), `draft_editor.dart` (the screen), `draft_list_view.dart` (all drafts), `held_answers.dart` (permissions and logins Claude waits for), `session_hunks.dart`, `signals.dart`, `whatsapp.dart`. The web page takes its logic from here (`web.dart`). The ownership rules above hold here too.
- It does all that the web page does. A new feature of the page goes into the package too. `DraftListView(link: …)` shows all drafts. The relay drops response headers but the type, so the phone names a PDF itself.
- PC out of reach (kuhy 2026-12-27): `DraftSession` with a `PhoneWriter` asks Claude Code on the phone, then the phone's small model (`phone_claude`, utils), only when nothing of the job went to the PC (`session_phone.dart`, `phone_items.dart`, `working_phone.dart`). What the phone wrote waits in the working copy and goes to `POST /api/drafts/<id>/phone` (`server/lib/src/phoneapi.dart`): it lands once, by its id, and never over newer text (then it is a proposal). Gmail, PDF, pictures and screenshots stay PC-only and say so. The web page has no `PhoneWriter`.
- `flutter/lib/src/phone/` is generated from the server's prompt source (`promptbase.dart`, `phoneprompts.dart`): after a change there run `cd server && dart run tool/phone_sources.dart` (`server/test/phone_sources_test.dart` fails on an old copy).
- Tests cover 100% of the lines, `app/` too (his demand; `scripts/nightly.sh` checks). `DraftEditor` syncs every 15 s, so a test ends with `pumpWidget(SizedBox())`, and `pumpAndSettle` hangs while Claude works.
- Release: raise `version` in `flutter/pubspec.yaml`, tag `draft_studio-v<version>`, then change `ref` in the apps.

## Commands

- run: `bash scripts/build.sh && DRAFT_STUDIO_CLAUDE=fake DRAFT_STUDIO_GMAIL=fake release/dev/draft_studio --port 8795` (live service: `systemctl --user status draft-studio`, http://127.0.0.1:8794/)
- install deps: `(cd server && dart pub get) && (cd flutter && flutter pub get) && (cd app && flutter pub get)`
- test: `(cd server && dart test) && (cd flutter && flutter test) && (cd app && flutter test)`
- gate-steps: `scripts/gate_steps.sh` (prints the same tests as commands under 60 s each)
- nightly: `scripts/nightly.sh` (server lines: `scripts/cover.sh`, in parts under 60 s each)
- flutter package: `cd flutter && flutter analyze && flutter test --coverage test/*_test.dart`
- test-changed: `scripts/test_changed.sh`
- e2e: `scripts/live.sh e2e` (fake Claude + fake Gmail, headless chromium on the built page; builds what is stale first). A whole live folder always through `live.sh`: it runs in groups that each hold a build slot under 60 s. One file: `cd server && dart test -P live test/live/e2e/<file>`
- capture-live: `scripts/live.sh capture` (screenshot capture on real headless chromium against a loopback test site; API in `server/lib/src/capture/capture.dart`)
- capture login (kuhy, once per site): `~/src/draft-studio/release/live/draft_studio capture login <url>`
- live smoke (real claude -p): `cd server && dart run tool/live_smoke.dart`
- live shots check (real claude -p, asked like kuhy, plans his cyber_Folks walkthrough; `shoot` runs it on headless chromium against the loopback mimic and grants the one impersonation; run `ask` 2+ times, LLM variance): `cd server && dart run tool/live_shots_check.dart ask <out.json> && dart run tool/live_shots_check.dart shoot <out.json>`
- live Gmail check (real connector, scratch server per script header): `cd server && dart run tool/gmail_live_check.dart setup --to <own address>`, then `press <id>` / `refused <id>`
- lint: n/a: dropped (kuhy, 2026-11-27)
- build: `bash scripts/build.sh`
- coverage: `(cd flutter && flutter test --coverage --reporter=failures-only)` (the Flutter package; server lines: `scripts/cover.sh`)
- coverage-gaps: `coverage-gaps flutter/coverage/lcov.info`
- deploy: `bash ~/src/draft-studio/scripts/deploy.sh` (pulls, builds into `release/build.<id>`, swaps the `release/live` symlink, restarts at once, checks `/version`; safe at any time, see Deploy model)
- restart under load (real systemd --user, throwaway instance): `scripts/live.sh deploy`

## Deploy model

- Live runs from: `~/src/draft-studio` (unit `draft-studio.service`, :8794), program and pages from the `release/live` symlink (a staged `release/build.<id>`), data in `~/.local/share/draft-studio`.
- `release/live` is never missing: a new link is renamed over it (`mv -T`). Prune keeps the 2 newest releases plus the live one; redeploying the live build stages under a fresh name. Check: `server/test/live/deploy/restart_test.dart`.
- Deploy command: `bash ~/src/draft-studio/scripts/deploy.sh`. It restarts the unit at once and never waits for work in flight (kuhy, 2026-11-27: "deploy at ANY TIME and it does not break any work in progress").
- Restart effects, the login window unit, grant/deny jobs, never-stuck boot and retries: `docs/deploy-restart.md`.
