/// Screenshot capture: real screenshots of web pages for how-to drafts, never
/// invented images.
///
/// Headless /usr/bin/chromium on its own persistent profile (`<data
/// dir>`/capture-profile),
/// driven over DevTools on a port chromium picks (never 9222, never kuhy's
/// display).
/// kuhy logs into a site once, himself, in a headed window on that profile:
///
///     draft-studio capture login https://panel.example/
///
/// The window closes itself once the login is done (loginwatch.dart: a login
/// page was seen and every
/// page is off it, one of the site's origin loaded, for 2 s) or after 10
/// minutes; closing it by hand
/// works too. Chromium drops cookies that have no expiry when it exits, and a
/// site's auth cookie is
/// often one: the window saves them to the profile's session-cookies.json
/// (0600, cookiejar.dart) while
/// open, and every headless run restores them before its first page and
/// refreshes them on the way
/// out, for 12 hours after the login. A fresh (incognito) shot never gets them.
/// A window that never
/// saw a login page (the profile still holds the login) closes after 12 s on a
/// loaded page of the origin.
///
/// A capture only reads: it clicks elements named in the spec, types only in a
/// `type` step kuhy allowed (never into a password field), never submits, and
/// every
/// non-GET request is failed before it is sent. Anything it may not do becomes
/// a
/// permission request kuhy grants or denies.
///
/// One exception (kuhy's decision, 2026-11-27): a CORS preflight for a read
/// passes,
/// i.e. an OPTIONS request whose `Access-Control-Request-Method` header (name
/// in any
/// case) is GET or HEAD. Without it the data calls of a single-page app on
/// another
/// origin (panel.cyberfolks.pl -> api.cyberfolks.pl) never go out and the shot
/// shows
/// a broken page. An OPTIONS without that header, or announcing POST/PUT/PATCH/
/// DELETE, is refused as before; so is the write itself.
///
/// A click that opens a new tab (window.open, target=_blank) moves the capture
/// to
/// that tab: later steps, the highlight and the screenshot run there, under the
/// same rules, and every other tab is closed (tabs.dart). A click that was
/// refused
/// stays on its own tab, so the refusal's screenshot outlines what was clicked.
///
/// HTTP API (JSON; errors are {"error": `<code>`, ...}):
///
/// POST /api/drafts/`<id>`/capture
///     body {"url": "https://...", "name": "`<slug a-z0-9->`",
///           "steps": [{"click": `<aim>`, "lands"?: "home" | "https://..."} |
///           {"wait": "`<visible text>`"}
///                     | {"goto": "https://..."} | {"shot": `<shot>`}
///                     | {"type": {"into": `<aim>`, "text": "`<up to 200
///                     chars>`"}}],
///           (`lands`: where the click leads; a click skipped as already in
///           effect opens it, already.dart)
///           (`type`: refused "input" until granted, like a click on a field;
///           replaces the field's
///            content, never submits; a password or non-field aim is 422
///            not-typable, why secret|not-a-field)
///           "highlight": `<aim>` | null,      null when the steps hold shots
///           "device"?: "desktop" | "phone"} phone: 390x844 CSS px at 3, touch,
///           iPhone agent (device.dart)
///     200 {"asset": "`<name>`-`<sha12>`.png", "md": "![](assets/`<asset>`)"}
///     no shot steps
///     200 {"shots": [{"name": `<shot name>`, "asset", "md"}, ...]}          a
///     walkthrough
///     409 {"error": "needs-permission", "request": `<request>`}
///     409 {"error": "login-required", "origin": "https://host", "url": `<spec
///     url>`}
///     409 {"error": "profile-busy"}            login window open, or a capture
///     running
///     400 {"error": "bad-spec",
///          "detail": "url" | "name" | "steps" | "step-`<n>`" | "highlight" |
///          "device" | "body"}
///     422 {"error": "no-target", "step": n | null, "text": ..., "seen":
///     [visible labels]}
///     422 {"error": "ambiguous-target", "step": n | null, "text": ...,
///     "count": n,
///          "seen": [the text around each match: its group or row]}
///          (step: the step index; a walkthrough shot's highlight names its
///          shot step, the one
///           highlight of a spec without shots stays null)
///     422 {"error": "covered-target", "text": ...}
///     502 {"error": "chromium-failed", "detail": ...}
///     502 {"error": "unguarded-target", "kind": `<target type>`, "detail":
///     ...}  no request interception
///     503 {"error": "no-chromium"}
///     504 {"error": "timeout"}                 $DRAFT_STUDIO_CAPTURE_TIMEOUT,
///     default 45 s
///     any error of a walkthrough except needs-permission also carries "shots":
///     [`<shot>`, ...], the
///          shots taken (and stored) before the failing step; absent when none
///          were taken
///     404 {"error": "not-found"}               no such draft
/// GET  /api/captures/pending      200 {"requests": [`<request>`, ...]} oldest
/// first
/// GET  /api/captures/`<rid>`/shot   200 image/png: the screen with the refused
/// target outlined
/// POST /api/captures/`<rid>`/grant  re-runs the capture with that step
/// allowed, once;
///                                 same responses as POST .../capture; 409
///                                 not-pending
///                                 optional body {"allow": [["POST",
///                                 "https://..."], ...]}: a partial grant
///                                 (partial.dart), see below; no body or no
///                                 `allow` grants the whole card
///                                 400 {"error": "not-blocked"}  a pair is not
///                                 in the card's `blocked`
///                                 400 {"error": "bad-allow"}    `allow` is not
///                                 a non-empty list of
///                                                               [method, url]
///                                                               strings (both:
///                                                               still pending)
/// POST /api/captures/`<rid>`/deny   re-runs the capture with that refusal
/// denied (see below):
///                                 same responses as POST .../capture; 409
///                                 not-pending, 404 not-found,
///                                 409 profile-busy (the request stays pending)
/// GET  /api/drafts/`<id>`/denials   200 {"denials": [{"request": ["POST",
/// "https://..."], "denied": `<epoch s>`}]}
///                                 the draft's kept denials, oldest first
///                                 (denials.dart); 404 not-found
/// POST /api/drafts/`<id>`/denials   {"clear": [[method, url], ...] | "all"}:
/// 200 with the listing after it
///                                 (clearing a write clears its OPTIONS twin);
///                                 400 {"error": "bad-clear"}
///
/// `<request>` = {"id": "`<16 hex>`", "draftId", "spec", "step": n, "stepText",
///              "reason": "deny-list" | "submit" | "input" | "request" |
///              "form-submit",
///              "detail": "`<stem>`" | "`<METHOD url>`", "allow": `<grant>`,
///              "grants": [`<grant>`],
///              "denials": [`<grant>`, ...], "status": "pending" | "granted" |
///              "denied", "created",
///              "shot": "/api/captures/`<rid>`/shot", "blocked": [["POST",
///              "https://..."], ...],
///              "announces": ["POST" | null, ...]}  aligned with `blocked`: an
///              OPTIONS preflight's
///              Access-Control-Request-Method upper-cased (the write it
///              announces), else null
/// `<grant>`   = {"step": n, "click": bool, "requests": [["POST",
/// "https://..."], ...]}  (denials: same shape)
///
/// `<aim>`  = "`<visible text>`"                       text, aria-label, title,
/// alt, button value or placeholder
///        | {"text": "`<visible text>`" | "role": "button",  one of the two;
///        role: icon-only buttons
///           "within": "`<visible text>`",           optional: inside the one
///           element showing it
///           "nth": n}                             optional: 1 first, -1 last,
///           in document order
///        details in aim.dart: never fuzzy; a miss or several matches is an
///        error Claude corrects
/// `<mark>` = `<aim>` | {"at": `<aim>`, "label"?: "`<up to 40 chars>`",
/// "shape"?: "box" | "circle"}
///          red outline or ellipse, arrow, label badge at the arrow's tail
///          (marks.dart)
/// `<shot>` = {"name": "`<slug>`", "highlight": `<mark>` | [`<mark>`, ... up to
/// 8] | null,
///           "fresh": true, "url": "https://..."}  fresh + url: logged out, see
///           below
///
/// Walkthrough (kuhy, 2026-11-27: the tool reproduces his screenshot
/// walkthrough by
/// itself): ONE browser run for an answer's ordered shots. Steps before the
/// first
/// shot are setup, never shot (kuhy's own account, e.g. "Zaloguj jako" on the
/// shares page); each shot is taken from the state the steps before it left,
/// with
/// its own highlight (red outline plus arrow, icon-only targets too). A `goto`
/// opens another URL of kuhy's. Because it is one run, a permission (the
/// impersonation POST) is asked once and granted once for every shot after it.
/// A denied click ends the walk: the shots so far, plus the next shot as the
/// page
/// before the click with the target outlined.
/// A fresh shot opens its `url` in a new incognito browser context
/// (Target.createBrowserContext, fresh.dart): no cookies, so a login page shows
/// its
/// form, and the session stays logged in. Its tab is armed like any other
/// (reads
/// only) and it skips the login check; it takes no clicks.
/// A spec that opens on a login URL (policy.is_login_url) and starts with shot
/// steps aims at the login
/// page: those leading shots run as fresh shots (runner._login_shots, before
/// the session tab opens
/// anything), so the page is shot instead of answered with login-required. Any
/// other target that lands
/// on a login page is still login-required.
///
/// A grant re-runs the whole capture from the start. A click allowance is spent
/// by
/// one run (see pending.dart). A granted request is kept for its walk (kuhy,
/// 2026-11-27): every re-run of the same walk within 10 minutes sends the same
/// (method, URL) again without a card, at any click step: the re-run after a
/// later
/// card is granted or denied (a tracker POST after the impersonation,
/// tests/test_capture_walk_service.dart) and Claude's fix runs after a 422. A
/// walk is
/// the chain of requests one capture started, in one draft (reuse.dart; the
/// body is
/// not compared, why is there). Another request, walk or draft, a denial, or an
/// expired grant: a card as before. Tests: tests/test_capture_reuse.dart.
///
/// Partial grant (kuhy, 2026-11-27: a card blocked the impersonation POST he
/// wanted and a chat/tracking
/// POST he did not): `allow` picks some of the card's `blocked` pairs (method
/// upper-cased, URL exact).
/// Those are granted, once, as before; the other `blocked` pairs become a
/// denial (failed again, never
/// sent, no new card, the capture still goes on to its shot) kept for the
/// chain's later re-runs like any
/// deny. The CORS preflight (OPTIONS, same URL) of a picked write is granted
/// with it, listed or not, and
/// the preflight of a write left blocked is denied with it; a SUBMIT pair has
/// none. Picking only a
/// preflight (the card lists OPTIONS when the preflight stopped the write) lets
/// it go out, and the write
/// behind it is the next card. Grant reuse (10 min, same walk) keeps only the
/// granted pairs. The denied
/// pairs are kept for the draft until cleared (denials.dart): every later run
/// fails them with no card.
/// The card shows one row per blocked pair (`announces` names a preflight's
/// write) and grants per row:
/// it posts exactly the allowed pairs as `allow`, or `/deny` when every row is
/// denied (web/src/lib/grantRows.ts).
///
/// Deny (kuhy's decision, 2026-11-27): "keep that request blocked, nothing is
/// sent,
/// take the screenshot anyway". It re-runs the capture with a denial, the
/// mirror of
/// a grant. Before, a deny cancelled the capture and the answer lost its image
/// (a chat/tracking widget's background POST after clicking "Domeny" lost every
/// shot).
///
/// - a refused request ("request", "form-submit"): the denied (method, url)
///   pairs are
///   failed again, never sent, and no longer stop the capture. It goes on to
///   its
///   screenshot, or to a refusal for something else (a new request).
/// - a refused click ("deny-list", "submit", "input": the step itself): a click
///   cannot
///   be continued past, since later steps depend on its result. The capture
///   ends at
///   that step: the shot is the page before the click with the target still
///   outlined
///   (the same picture kuhy saw on the card), the later steps and the spec's
///   highlight
///   are skipped. Nothing is clicked.
/// - a denial only blocks, so it is kept for the whole run of that capture
///   (`denials`, carried by every later request of the chain, granted or
///   denied), and its denied
///   (method, url) pairs for every later run of the draft until kuhy clears
///   them (denials.dart);
///   a click grant is spent by one run, a denial never is. Denied requests
///   apply on every step.
/// - the re-run keeps a click kuhy had allowed before (the "Zapłać" case: click
///   allowed,
///   its POST denied); it never allows the denied refusal itself.
///
/// Claude's own screenshots (shots.dart, held.dart, heldapi.dart, walks.dart):
/// docs/claude-shots.md.
library;

export 'package:draft_studio_server/src/capture/aim.dart';
export 'package:draft_studio_server/src/capture/browser.dart';
export 'package:draft_studio_server/src/capture/errors.dart';
export 'package:draft_studio_server/src/capture/page.dart';
export 'package:draft_studio_server/src/capture/spec.dart';
export 'package:draft_studio_server/src/capture/spent.dart';
