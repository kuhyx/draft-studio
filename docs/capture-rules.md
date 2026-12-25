# Screenshot capture rules (split out of CLAUDE.md)

You can find the API shapes in `server/lib/src/capture/capture.dart`.
You can find the rules for Claude's own screenshots in `docs/claude-shots.md`.
We use "the user" for the man with the `kuhyx` GitHub name.

## The shot tool only reads the site

- The screenshot code in `server/lib/src/capture/` only reads the site.
  - It clicks the things that you name in the `spec`.
  - It types text only in a `type` step that has a grant.
  - It never types a password.
  - It never sends a form.
  - It fails each non-GET request before the request leaves.
- Each time it says no, it files a request.
  - The user can grant or `deny` that request.
  - You must never change `policy.dart` or `guard.dart` to skip the ask.
- The tool marks a click as done only after a check.
  - The guard must first get each write that `chromium` told the tool about.
  - The guard still checks requests while the browser shuts down (`cdp.drain`).
- The user let one case break this rule on 2026-11-27.
  - The page `panel.cyberfolks.pl` calls `api.cyberfolks.pl`.
  - The browser sends this call from one site to a new one.
  - A `CORS` `preflight` can tell you of a read.
  - This means `OPTIONS` with `Access-Control-Request-Method` set to GET or HEAD.
  - The check takes those two words in any case.
  - The guard lets such a `preflight` pass (`capture/preflight.dart`).
  - The guard still blocks any other `OPTIONS` request.
  - The guard still blocks the write too.

## A `deny` blocks one request and keeps the shot

- The user set this rule on 2026-11-27.
  - The user said these words: `"keep that request blocked, nothing is sent, take the screenshot anyway"`.
  - This rule takes the place of `"cancel the capture and drop the image"`.
- The `/deny` route runs the shot again with a `Denial` (`capture/spec.dart`).
  - The tool keeps that `Denial` for the whole run.
  - The guard fails the blocked request again.
  - After that, the fail does not stop the run.
  - A blocked click ends the shot run at that click.
  - The tool takes the shot before the click.
  - It draws a line round the aim.
- The guard sends nothing but GET unless the user gave a grant.
  - This rule leaves `policy.dart` as it was.
  - You can find more facts in `capture/capture.dart`.

## One walk takes all the shots that Claude asks for

- The user told us this on 2026-11-27: `"the tool does it, not me"`.
- One `spec` may hold `shot` and `goto` steps.
  - So one browser run takes each shot that Claude asks for.
  - It takes them first to last, as Claude lists them.
  - The tool never shoots the first steps that come before the first shot.
  - The user grants an ask once for all the shots.
  - You can take the `Zaloguj jako` `POST` as a case of such an ask.
- A `fresh` shot gets a new private window with no sign in (`capture/fresh.dart`).
  - So the tool can shoot a sign in page.
  - It keeps the user signed in.
- Each aim must give an exact match (`capture/aim.dart`).
  - An aim names a text, or an `role: "button"` that shows just a small mark.
  - You can scope it with `within` and `nth`.
  - The tool never takes a near match.
- The `deny-list` also holds the stems `Zakończ udostępnianie` and `end sharing`.
  - Those buttons end the `cyber_Folks` share.
- You can find the mock site and live test in `server/test/live/capture/walk_test.dart`.

## The tool can use a grant again

- The user set this rule on 2026-11-27.
- The tool lets each new run of the same walk use a grant again.
  - You get this for 10 minutes.
  - You get this for runs after you grant or block a later card.
  - Claude's fix runs get it too.
  - The run must send the same `method` and URL.
  - A click must send the request.
  - The run must also have the same draft.
  - You can read `capture/reuse.dart` and `server/test/capture/reuse_test.dart`.

## The tool keeps each `deny` for the draft

- The user set this rule on 2026-11-27.
  - Each walk made a card for the `robofolks` chat tool's `OPTIONS .../request`.
  - The user had to `deny` that card by hand each time.
- The tool saves each pair of `method` and URL that the user blocked.
  - A `deny` can cause the block.
  - The rest of a part grant can cause it too.
  - The tool also saves the `OPTIONS` twin.
  - It skips the twin when that same choice gave the twin a grant.
  - The tool writes them per draft to `drafts/<id>/denials.json` in one `atomic` write.
- Each later run of that draft fails the saved pair again.
  - It shows no card, and it still takes the shot.
  - You get this in any walk.
  - You get this after each new server start too.
  - The server does this until you clear the pair.
- A saved `deny` only blocks the request.
  - It does not change `policy.dart` or `guard.dart`.
  - The tool never writes it into a new card.
  - The tool does not keep a click that the user blocked.
  - A grant lifts the pair and its twin.
  - Each change to the list bumps the feed.
- You can read the list with `GET /api/drafts/<id>/denials`.
  - You can clear pairs with `POST ... {"clear": [[m, url], ...] | "all"}`.
  - When you clear a write, you also clear its twin.
  - You can find the code in `capture/denials.dart`.
  - You can read these tests:
    - `server/test/capture/denials_test.dart`
    - `service_kept_denials_test.dart`
    - `service_reuse_test.dart`
    - `server/test/live/capture/denials_test.dart`
- Other drafts still make a card for the pair.
  - Grants give you just the 10 minute window of the walk.

## The user can grant just a part of a card

- The user set this rule on 2026-11-27.
- You send `POST /api/captures/<id>/grant {"allow": [[method, url], ...]}` to the server.
  - It sends only those blocked pairs.
  - It gives back 400 `not-blocked` for any other pair.
  - The guard still blocks the rest.
  - Each `preflight` gets the same choice as its write (`capture/partial.dart`).
  - You can read these tests:
    - `server/test/capture/partial_test.dart`
    - `server/test/live/capture/partial_test.dart`
- The user gave a yes to the card mock on 2026-11-27.
  - The card shows one row per blocked pair, with `deny` and `allow`.
  - The `deny-rest` and `allow-rest` buttons set only the rows that have no choice yet.
  - You must set each row before the card turns the send button on.
  - The card never picks a default for you.
  - The send button sends the server exactly the pairs that you let pass.
  - If you block all the pairs, the send button calls the `/deny` route.
- An `OPTIONS` row may have an `announces` field that names a write.
  - The card shows that row as the write, with a `preflight` mark.
  - The card still posts the `OPTIONS` pair.
  - You can find this code in `app/lib/src/held_cards.dart`.
  - The package keeps it in `flutter/lib/src/held_card.dart`.
- A click card has no `blocked` list.
  - It keeps its `deny` and `allow` buttons.
  - Each of those two buttons does its act at once.
- The large shot view of a card with rows has only a close button.
  - An `allow` button there would wipe the `deny` of a row.

## A card names the write that a `preflight` asks for

- The user asked us for this rule on 2026-11-27.
  - The `robofolks` card showed only `OPTIONS <url>`.
- The `announces` field of a card has one value per `blocked` pair.
  - It names the write that the blocked `preflight` asks for.
  - It takes `Access-Control-Request-Method` in caps, or else it holds `null`.
  - The pair stays `["OPTIONS", url]`, so grants match it as before.
  - You can find the code in `capture/guard.dart`.
  - You can read these tests:
    - `server/test/capture/guard_test.dart`
    - `server/test/live/capture/deny_test.dart`

## Claude can plan its own walks

- The server runs shots with the same `walk` tag as one `spec` (`server/lib/src/walks.dart`).
  - The code in `shotaim.dart` cleans aims that hold blank values from the form.
  - When the server checks each URL, it reads what the user told it too.
  - It counts those words as the user's text.
  - You can read the test `server/test/shots_walk_test.dart`.
  - The test runs a fake Claude with `[walk]`, and one grant lands each shot.
- A shot has a mark, and the next click may name the same text.
  - Then the tool must point both of them at one thing.
  - You get the same rule for two small marks in one `within`.
    - This means two marks with the same role.
  - You can find this code as `align` in `walks.dart`.
  - In draft `462fb46c512a`, two fix calls picked two `nth` values, 1 and 2, for `Domeny`.
  - On build, the click takes the aim of the mark.
  - When you join a fix, you keep the aim of the fixed shot.
  - You can read `server/test/walks_test.dart` and `walk_two_menus_test.dart`.

## The server shuts the sign in window for you

- The user set this rule on 2026-11-27: `"I logged in and the loading still shows"`.
- So the user never has to close the window by hand.
- The file `capture/loginwatch.dart` shuts the window with `DevTools`.
  - First, it must see a sign in page.
  - Then the tool needs each page to stay off it for 2 seconds.
  - The code tests this with the shot tool's own `policy.isLoginPage`.
  - It also shuts the window after 10 minutes.
  - Then the hold runs its `retry` step.
- The `chromium` exit drops `cookies` that have no end date.
  - So the window saves them to `capture-profile/session-cookies.json`.
  - It writes the file with mode `0600` and keeps it for 12 hours (`capture/cookiejar.dart`).
  - Each `headless` run loads those `cookies` and saves them again.
  - You must never log their values.
- Some windows never show a sign in page.
  - The browser may still hold the sign in on disk.
  - A clean close keeps the `localStorage` key `@react-set/auth/info` of the site.
  - Or the code missed the form, which came and went between two polls.
  - The tool shuts such a window after 12 seconds.
  - It needs a page of the `origin` that is up (`unseenS`).
- You can find the mock SPA in `server/test/live/capture/site/spa/`.
  - You can read these tests:
    - `server/test/capture/loginwatch_test.dart`
    - `cookiejar_test.dart`
    - `server/test/live/capture/login_test.dart`

## The tool can shoot a sign in page

- The user set this rule on 2026-11-27.
  - The user wrote `"screenshot of .../security/login"` as step 1 of a guide.
- An aim at a sign in page does not mean you must sign in.
- A `spec` may start on a sign in URL, and `policy.isLoginUrl` finds it.
  - The tool runs its first shots in the `fresh` window with no sign in.
  - It takes them before the session loads any page (`_loginShots` in `capture/runner.dart`).
- A walk may hold a session shot with no steps.
  - That shot may take a sign in URL.
  - If both are true, `walks.dart` gives the shot the `fresh` flag.
  - The prompt tells Claude to plan it as `fresh`.
- An aim may name a page that is not for sign in.
  - The site may then show a sign in page in its place.
  - The tool still marks that run as `login-required`.
- You can read these tests:
  - `server/test/capture/walk_runner_test.dart`
  - `server/test/walks_test.dart`
  - `server/test/live/capture/walk_test.dart`

## The tool can skip a click that you do not need

- The user set this rule on 2026-11-27.
  - The `cyber_Folks` site keeps a user switch for 1 hour.
  - So a new run finds no `ZALOGUJ JAKO` button.
- The tool may skip a click that has no aim.
  - It logs each such skip.
  - It skips a click only when the page already meets the goal (`capture/already.dart`).
- The goal joins two things.
  - The goal takes the `wait` step right after the click.
  - It also takes the mark of the next session shot.
- The goal holds when the wait text shows (`Page.seen`).
  - The tool must also find the mark on the page.
  - Or else the tool sends a GET for the `origin` root and checks there.
  - The tool then polls that root page for the wait text.
- Some goals have no wait and no mark to check.
  - The tool cannot tell which state it sees then.
  - Then, or when the goal does not hold, it gives `no-target` as before.
- The plan step puts a state-only `wait` after such clicks.
  - The plan step never plans a click that ends a session.
  - A fix never moves a button aim to text that does not fit.
  - You can find this rule in `prompts.dart`.
- A skip must leave the walk where the click would have left it.
  - The user set this rule on 2026-11-27, from draft `462fb46c512a`.
  - The side list of the site shows the text „`Domeny`” on each page.
  - So the tool took the main page shot on the shares page.
- So a click names the page where it `lands`.
  - You use "home" to name the `origin` root.
  - You can also name a URL from the user's text.
  - The `Shot.urls` code adds that URL to the `allow-list`.
- A skipped click loads that page, and the tool checks the goal only there.
- A click may have no `lands` value.
  - You can take a click on a top bar as a case.
    - That bar does not leave the page.
  - An old plan may also lack it.
  - Then the tool checks this page first and the root next.
- You can read these tests:
  - `server/test/capture/already_test.dart`
  - `already_lands_test.dart`
  - `server/test/live/capture/already_test.dart`
  - `menu-shares.html`

## The tool can mask three URL keys that each run sets

- The user set this rule on 2026-12-04.
  - The tool could not shoot the `Google Business Profile` shop search.
  - Each run changed its `batchexecute?...&f.sid=...&_reqid=...` URL.
  - So a grant never matched the new run.
- You will find four parts that mask some URL values to match requests.
  - You should read the list below as the four parts.
  - `grant`
  - `deny`
  - `reuse`
  - `spent`
- The list `volatileKeys` in `capture/volatile.dart` names those keys.
  - You can see the keys `f.sid`, `_reqid` and `zx` in it.
- Each request must still match the `method`, `origin` and path.
  - It must also match each other key and value.
- The list names each key, and you never write a wild card there.
  - The guard still blocks all that has no grant.
  - You can read `server/test/capture/volatile_test.dart`.

## Desktop tabs use a plain Chrome name

- The user set this rule on 2026-12-04.
  - The `Anubis` wall of `panoramafirm.pl` blocked the shot.
- Desktop tabs get the agent string of the `chromium` app.
  - The tool reads `HeadlessChrome/` in that string as `Chrome/`.
  - You can find this as `desktopFor` in `capture/device.dart`.
  - The file `capture/arm.dart` sets it from `Browser.getVersion`.
  - You can read `server/test/live/capture/device_test.dart`.

## The tool lays out marks with care

- The user set this rule on 2026-12-04.
  - Users saw point lines that crossed.
  - A tag hid the text that asks for a yes.
- The `place` code in `capture/script_mark.dart` picks the side and length of each point line.
  - It scores the cost of each choice.
  - You must keep each `label` off the aim lines, page text.
  - You must also keep each tag off each other tag.
  - You must not let point lines cross or touch each other.
  - The tool keeps the old point line when it has room.
  - You can read `server/test/live/capture/marks_layout_test.dart`.
