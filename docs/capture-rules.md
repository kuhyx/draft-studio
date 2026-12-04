# Screenshot capture rules (split out of CLAUDE.md)

The capture API shapes live in `draft_studio/capture/__init__.py`; Claude's own
screenshots in `docs/claude-shots.md`.

- Screenshot capture (`draft_studio/capture/`) only reads pages: clicks named
  elements, types only in a granted `type` step (never a password), never submits, fails every non-GET before it is sent.
  Each refusal is a permission request kuhy grants or denies; never widen
  `policy.py` or `guard.py` to skip asking. A click is settled only once every
  write chromium announced reached the guard, and the browser shuts down with
  the guard still answering (`cdp.drain`). One exception (kuhy,
  2026-11-27, panel.cyberfolks.pl calls api.cyberfolks.pl cross-origin): a CORS
  preflight announcing a read, i.e. OPTIONS with `Access-Control-Request-Method`
  GET or HEAD (any case), passes (`capture/preflight.py`). Any other OPTIONS and the
  write itself stay refused.
  Deny (kuhy, 2026-11-27): "keep that request blocked, nothing is sent, take the screenshot
  anyway", no longer "cancel the capture and drop the image". `/deny` re-runs the capture with a
  denial (`capture/spec.py` `Denial`, kept for the whole run): the denied request is failed again
  and no longer stops it; a denied click ends the capture there, shot before the click with the
  target outlined. Nothing non-GET is sent without a grant, `policy.py` is unchanged. Details in
  `capture/__init__.py`.
  Walkthrough (kuhy, 2026-11-27: "the tool does it, not me"): one spec may hold `shot` and `goto`
  steps, so one browser run takes an answer's ordered shots (setup steps before the first shot
  are never shot) and a permission such as the "Zaloguj jako" POST is granted once for all of
  them. A `fresh` shot runs logged out in a new incognito context (`capture/fresh.py`), so a login
  page can be shot without logging kuhy out. Targets are exact aims (`capture/aim.py`): text or
  icon-only `role: "button"`, scoped by `within` and `nth`, never fuzzy. "Zakończ udostępnianie"
  / "end sharing" are deny-list stems (they end the cyber_Folks account share).
  Mimic site + E2E: `tests/capture_live/test_walk_live.py`.
  Grant reuse (kuhy, 2026-11-27): a granted request is reused by every re-run of the same walk
  for 10 minutes (after a later card is granted or denied, and Claude's fix runs): the same
  method + URL, sent by a click, same draft (`capture/reuse.py`, `tests/test_capture_reuse.py`).
  Kept denials (kuhy, 2026-11-27: every walk carded the robofolks chat widget's `OPTIONS .../request`, denied
  by hand each time): a denied (method, URL) pair, from a deny or the rest of a partial grant, plus its
  OPTIONS twin unless that decision granted it, is stored per draft (`drafts/<id>/denials.json`, atomic) and
  failed again with no card, shot still taken, in every later run of that draft, any walk, across restarts,
  until cleared. It only blocks, `policy.py`/`guard.py` unchanged, and is never written into a new card. A
  denied click is not kept; a grant lifts the pair and its twin; a change bumps the feed. `GET
  /api/drafts/<id>/denials`, `POST ... {"clear": [[m, url], ...] | "all"}` (a write takes its twin)
  (`capture/denials.py`, `tests/test_capture_kept_denials.py`, `tests/test_capture_denial_reuse.py`,
  `tests/capture_live/test_denials_live.py`). Other drafts still card; grants alone keep the 10-min walk window.
  Partial grant (kuhy, 2026-11-27): `POST /api/captures/<id>/grant {"allow": [[method, url], ...]}` sends only those blocked
  pairs (400 `not-blocked` otherwise), the rest stay denied, preflights follow their write (`capture/partial.py`,
  `tests/test_capture_partial.py`, `tests/capture_live/test_partial_live.py`). Card UI (kuhy approved the mockup,
  2026-11-27): one row per blocked pair with deny and allow, deny-rest/allow-rest decide only undecided rows, send stays
  off until every row is decided (no silent default) and posts exactly the allowed pairs (all denied: `/deny`); an
  OPTIONS row whose `announces` names a write shows as that write with a preflight mark but posts the OPTIONS pair
  (`web/src/lib/grantPick.ts`, `grantRows.ts`, `editorPicks.ts`; E2E `tests/e2e/test_grant_rows.py`). A click refusal
  (no `blocked`) keeps its immediate deny/allow; the large shot view of a card with rows has only close (an allow there
  would undo a row's deny).
  A card's `announces` (kuhy, 2026-11-27: the robofolks card read only `OPTIONS <url>`) names, per `blocked`
  entry, the write a refused preflight announced (its Access-Control-Request-Method upper-cased, else null);
  the pair stays `["OPTIONS", url]`, so grants match as before (`guard.py`, `tests/test_capture_announces.py`,
  `tests/capture_live/test_denials_live.py`).
  Claude's own walkthroughs: captures sharing a `walk` id run as one spec (`draft_studio/walks.py`,
  aims normalised from schema sentinels in `shotaim.py`); kuhy's instruction counts as his text
  for allowed URLs. Tests: `tests/test_shots_walk.py`; editor E2E `tests/e2e/test_walk_card.py`
  (fake Claude `[walk]`, one allow on the card lands every shot).
  A shot's highlight and the click right after it on the same text (or icon role in the same `within`)
  aim at one element (`walks.py` `align`, draft 462fb46c512a: two fix calls picked „Domeny” nth 1 and nth 2):
  on build the click takes the highlight's aim, on a merged fix the fixed capture's side wins (`tests/test_walk_align.py`).
- Login window (kuhy, 2026-11-27: "I logged in and the loading still shows"): nobody closes it by hand.
  `capture/loginwatch.py` closes it over DevTools once a login page was seen and every page is off it for
  2 s (the capture's own `policy.is_login_page`), or after 10 min; the hold's retry then runs. Cookies
  with no expiry die with chromium, so the window saves them to `capture-profile/session-cookies.json`
  (0600, 12 h, `capture/cookiejar.py`) and each headless run restores and refreshes them; never log values.
  A window that never shows a login page (the profile still holds the login, localStorage like the panel's
  `@react-set/auth/info` survives the clean close; or the form came and went between two polls) closes
  after 12 s on a loaded page of the origin (`UNSEEN_S`). Mimic SPA: `tests/capture_live/site/spa/`.
  Tests: `tests/test_loginwatch.py`, `tests/test_cookiejar.py`, `tests/capture_live/test_login_live.py`.
- Login page shots (kuhy, 2026-11-27: step 1 of his guide is "screenshot of .../security/login"): aiming at
  a login page is not a need to log in. A spec opening on a login URL (`policy.is_login_url`) runs its
  leading shots logged out in the fresh context before the session opens anything (`runner._login_shots`);
  a stepless session capture of a login URL in a walk is flagged fresh (`walks.py`); the prompt tells Claude
  to plan it `fresh`. A NON-login target landing on a login page is still login-required.
  Tests: `tests/test_capture_walk_runner.py`, `tests/test_walks_login.py`, `tests/capture_live/test_walk_live.py`.
- Already-switched state (kuhy, 2026-11-27: cyber_Folks keeps an impersonation for 1 h, so a re-run has no
  "ZALOGUJ JAKO"): a click with no target is skipped (logged) when its goal already holds, `capture/already.py`.
  Goal = the `wait` right after the click plus the next session shot's highlight; it holds when the wait text shows
  (`Page.seen`) and the highlight resolves on this page, else after a GET of the origin root (wait polled). Nothing
  to tell apart (no wait, no highlight) or not met: `no-target` as before. The planner puts a state-only `wait`
  after such clicks and never plans end-session clicks; a fix never retargets an action button to unrelated text
  (`prompts.py`). A skipped click leaves the walk where the click would have (kuhy, 2026-11-27, draft 462fb46c512a:
  the panel's side menu shows „Domeny” on every page, so the dashboard shot was taken on the shares page): a click
  names where it `lands` ("home" = origin root, or a URL from kuhy's text, which `Shot.urls` allow-lists), and a
  skipped one opens it and checks the goal only there; no `lands` (a banner that stays put, older plans) keeps the
  here-then-root check. Tests: `tests/test_capture_already.py`, `tests/test_capture_already_lands.py`,
  `tests/capture_live/test_already_live.py`, `tests/capture_live/test_already_lands_live.py` (`menu-shares.html`).
- Per-run URL tokens (kuhy, 2026-12-04: the Google Business Profile lookup could not be shot, its
  `batchexecute?...&f.sid=...&_reqid=...` changed on every run, so a grant never matched the re-run): a grant,
  a kept denial, a walk's reuse and the spent journal compare requests with the values of the query keys in
  `capture/volatile.py` `VOLATILE` (`f.sid`, `_reqid`, `zx`) masked; method, origin, path and every other key and
  value must still match. The list is named, never a pattern; the guard still refuses all that nothing granted
  (`tests/test_capture_volatile.py`).
- Desktop agent (kuhy, 2026-12-04: panoramafirm.pl's Anubis wall refused the capture): desktop tabs get
  chromium's own agent with "HeadlessChrome/" read as "Chrome/" (`device.py` `desktop`, set from
  `Browser.getVersion` in `arm.open_page`; `tests/capture_live/test_device_live.py`).
- Mark layout (kuhy, 2026-12-04: crossing arrows, a label over consent text): `script_mark.py` `place` picks each
  arrow's side and length by cost (labels off outlines, other labels and the page's text; arrows neither crossing
  nor touching); with room the old arrow stays (`tests/capture_live/test_marks_layout_live.py`).
