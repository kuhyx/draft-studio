# Claude takes its own screenshots

You can find the code in `server/lib/src/shots.dart`, `held.dart` and `heldapi.dart`.
We split this doc out of `server/lib/src/capture/capture.dart`.
You can still find the facts on the API in that file.

```text
Draft studio's Claude asks for screenshots in its answer (`captures`, see
server/lib/src/prompts.dart) and the server takes them BEFORE kuhy sees the
answer. A URL not written in kuhy's text is never opened. A 422 no-target or
ambiguous-target goes back to Claude with `seen`, at most twice; then, like any
other failure or an expiry (7 days, or the request pruned), the image
line is dropped and recorded as {"key", "reason"} in `dropped`.

Claude's walkthroughs (server/lib/src/walks.dart): captures sharing a `walk` id become ONE
capture spec in answer order (each capture's steps, then its shot step; `fresh` ones
open their own URL logged out), so the impersonation is asked once for the whole guide.
Every URL of a walk (start, each goto, each fresh shot) must be in kuhy's text or his
instruction for this ask; one bad URL or malformed capture drops the whole walk. A 200
`shots` reply fills the slots by name (a slot with no shot, e.g. after a denied click, is
dropped as "not-shot"); a 409 puts every slot of the walk on the same request id, so a
grant or deny moves them together; the `shots` of a failed run stay taken (a later run
replaces them, an error never drops them); a 422 `step` is mapped to the capture it belongs to
(its step index, null for its highlight) before Claude fixes that one capture, and the
whole walk runs again. A fix run stays in the walk (`follows` its request id), so it
reuses the walk's grants for 10 minutes (capture/reuse.dart): no new impersonation card.

POST /api/drafts/<id>/propose   200 {"replacement", "from", "to", "stripped": [...], "dropped": [<drop>],
                                "partial": bool, ...}  partial: some screenshot is missing (the proposal
                                keeps `missing` = their keys); an answer none of whose screenshots was taken
                                is NOT released: 202 {"held": <held>} with `failed` (kuhy 2026-11-27)
POST /api/drafts/<id>/brief | /intake   (first draft) 200 {"questions": [], "state", "stripped", "dropped"}
    both: 202 {"held": <held>} while a capture waits on kuhy or the profile
GET  /api/drafts/<id>/held      200 {"held": [<held>], "released": [<released>]} oldest first
POST /api/drafts/<id>/held      {"retry": "<held id>"}: re-run its login/busy captures (after
                                `capture login`; a failed hold: every dropped one, from the start);
                                200 with the new listing, 404 no such held id
                                {"collect": ["<held id>", ...]}: forget released ones the client
                                showed, and failed holds (dismiss); 200 {"collected": n};
                                400 {"error": "bad-held"}
POST /api/drafts/<id>/held/<held id>/login   body {"origin": "https://host"} (one of <held>.login)
                                202 {"started": true}: `draft_studio capture login <origin>`
                                runs in its own systemd unit (a restart adopts it); when its window
                                closes (by itself after the login, at the 10 min timeout, or by hand)
                                the server retries that
                                hold by itself (client: keep polling GET .../held)
                                409 {"error": "profile-busy"}   login window open or profile held
                                400 {"error": "bad-origin"}     origin not in the hold's `login` list
                                404 {"error": "not-found"}      no such draft or held id
                                502 {"error": "login-failed"}   the login process did not start
                                (loginapi.dart)

<held>     = {"id": "<16 hex>", "kind": "proposal" | "draft", "from": n | null, "to": n | null,
              (from/to: the span in the draft text as it is now, ask-time positions carried through every
              edit since; null for a first draft or once an edit touched the span: shotout.dart `movedSpan`)
              "requests": [<request>],  pending permission requests: grant/deny them as above
              "login": ["https://origin", ...],  log in, then POST .../held {"retry": id}
              "busy": bool,             profile was busy (login window open): retry
              "tries": n,               retries run so far (a login window closed without a login
                                        still bumps it, so the client sees the hold move)
              "failed": [<drop>]}       a proposal asking for screenshots of which none was taken
                                        (shotout.dart `failed`): held, not released as text-only, with
                                        no request/login/busy; retry or dismiss it, it never expires
<released> = proposal: {"id", "kind", "replacement", "from", "to", "span", "previous",
                        "stripped", "dropped", "partial"}  apply only while the doc still holds `span`
             draft:    {"id", "kind", "questions": [], "state", "stripped", "dropped", "partial"}
                        (a first draft is never held for failed shots: there is no old image to lose)
                        already saved server-side (phase "editing")
<drop>     = {"key": "<capture key>", "reason": "expired" | "url" | "bad-spec" |
              "no-request" | "<capture error code>"}

A grant or deny (POST /api/captures/<rid>/grant|deny) answers as before and
also moves the held answer that waits on <rid>: a 409 needs-permission
re-links it to the new request, a 200 fills its image, and once no capture
waits the answer is released. A deny never drops the image line.

Old images (server/lib/src/keepimg.dart): an image line the span (or the revised replacement) held
and the answer lacks is put back, unless its new shot of the same step exists (the n-th lost
image pairs with the n-th marker of its changed hunk) or the instruction asks to remove images.
```
