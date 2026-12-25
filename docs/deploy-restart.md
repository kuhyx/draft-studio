# Deploy model: restart details (split out of CLAUDE.md)

## You lose no work when the server starts again

- Each request that waits on Claude has a job file, `<data>/jobs/<id>/job.json`.
  - You get such a file for `brief`, `intake`, `ask` and `propose` (`server/lib/src/jobs.dart`).
- The server puts its `claude -p` call in its own `systemd-run --user` `unit`.
  - You can find this in `detach.dart`, `callrun.dart` and `durable.dart`.
  - A server stop does not stop that call.
  - You will find `KillMode` set to `control-group` for the `draft-studio` `unit`.
  - So a stop would kill a child that the server just cuts loose.
- The next server plays the live jobs again (`boot.dart`, `resume.dart` `resumeJobs`).
  - It reads each done call from the log of the job.
  - It gives each live call the time to end.
  - It starts a dead call once more, and then marks it failed.
  - You can use `GET /api/busy` and `POST /api/jobs/<id>/retry`.
- The server adds the job tag to what it saves, in one `atomic` write.
  - You get this for `Store.save(job:)`, a `proposals.json` entry and a `held` entry.
  - The `replay` step in `jobapi.dart` skips a job when the server has its text.
  - It asks `Store.landed`, or `HeldStore.byJob` for a `held` entry.
  - So a new play saves each `brief`, `intake`, `ask` or `propose` once.
  - You can read `server/test/landing_test.dart`.
- You can lose only one thing, the log line of a `proposal`.
  - The app never writes that line twice.
- After `SIGTERM`, the server gives the write of Claude's text up to 15 seconds.
- The app keeps ask cards and each held text as files.
  - So you can still use them after the server starts again.
  - You can read `server/test/restart_cards_test.dart`.
- Each live tab joins the `SSE` stream again and loads fresh data.
  - A new build loads a tab again only after the tab saves its edits.

## A server stop leaves the sign in window live

- The server gives the sign in window its own `unit` (`loginwin.dart`, `ds-login-<hold>-*`).
  - The app tracks it in `<data>/login-window.json`.
- A new server takes on a live window and waits for it.
  - Then it gives the hold one new try.
  - It also gives a new try for a window that died in the gap.
  - You can read `server/test/live/deploy/login_test.dart`.
- The server runs that new try as the `held-retry` job.
  - Its op is `retry`, it sends `{hold, window}`, and it calls `Resumable.retryHeld`.
  - The card button starts the same job with `POST /api/drafts/<id>/held {"retry": id}`.
  - You need no sign in window for that button.
- The job writes its own tag into the entry that it saves.
- A new server may find that its window already has such a job.
  - It asks `Jobs.find` for a `running` or `done` job.
  - Then it only clears the window file.
  - So you never get two new tries (`server/test/held_retry_test.dart`).

## The server runs each grant and `deny` as a job

- You can find their code in `heldjobs.dart`.
  - It has the ops `grant` and `deny`, and it takes `{rid, body}`.
- The server writes the job file before it claims the request.
  - You use that file for the new shot run and the `held` slot move.
- A server stop half way leaves the job `running`.
  - The next server plays it again.
  - It does nothing when the slot does not wait on that request.
  - Or else it runs the same choice again from the saved entry.
  - It makes the call `PendingStore.claim(resume: true)`.
  - A live shot run makes the job wait in line (`resumeWaitS` in `capture/service.dart`).
- At boot, the server keeps each request that has a grant.
  - You get this for each such request that a hold waits for.
  - You can find this list in `HeldStore.waitingRequests`.

## One grant lets one write pass

- The user set this rule on 2026-11-27.
- The guard logs each pair of `method` and URL that has a grant.
  - It puts the log in the entry of the request.
  - It calls `fsync` on that log right before it lets the write leave.
  - You can find this in `capture/spent.dart` and `PendingStore.spend`.
  - If the guard cannot write the entry, it fails the request as `unjournaled`.
- A new play drops the logged pairs from each grant.
  - It also drops them from the grants that the walk can `reuse`.
  - It fails them in that run only, like a `deny`.
  - It shows no card, and it still takes the shots.
  - The server fails a walk that needs the write to go on.
  - Then Claude's fix run makes a card for the user again.
- The guard fails closed.
  - It never sends a pair again that got two grants and left once.
- You can run `server/test/heldjobs_test.dart`, which checks for exactly one write.
- With `DRAFT_STUDIO_JOBS=files`, the server keeps job files and runs Claude in-process.

## The server never leaves a hold stuck

- The user set this rule on 2026-11-27.
- At boot, `Resumable.resumeHeld` runs `heldsweep.dart` once.
  - It does this after it starts the job `replay` runs.
- This check needs two facts on a `held` entry.
  - No job from the `replay` owns that entry.
  - A run took the choice on its request.
  - No one saw that run to its end.
  - Then the check makes a new shot request, with a fresh card.
  - The check sends nothing.
- The check gives the `retry` job to `busy` or new slots.
  - It frees each entry that has all its slots done.
- A grant, `deny` or new try can hit a fail that lasts.
  - You get the same rule in a `replay` and live.
  - Then `HeldApi.abandon` drops what the job waits for as `failed`.
  - The app shows the hold as failed, with `retry` and `dismiss` buttons.
  - You can read `server/test/heldjobs_test.dart` and `held_edges_test.dart`.

## You can give a hold a new try with no window

- The user set this rule on 2026-11-27.
- A sign in row on the ask card also has a `retry` button.
  - That button shows just a small mark.
  - You can find it in `app/lib/src/held_cards.dart` and `flutter/lib/src/held_card.dart`.
  - It takes the `retry` sign and text name that we have.
- The button calls `POST /api/drafts/<id>/held {"retry": id}`, which is a job.
  - The job runs the sign in shots of the hold again at once.
  - You may already have a sign in that holds.
  - You may get late `cookies`, or you may shut the window by hand.
  - You need no window for such a hold.

## You should know these facts on a new start

- The design kills the `Chromium` shot run when the `unit` stops.
  - You find the only network guard in that `unit`.
  - The server plays the job back to do the cut run again.
- You may have a repo copy that the Python `deploy.sh` last set up.
  - On that copy, the first run of the new script pulls the code.
  - Then `scripts/build.sh` stops the run by design.
  - That old script would set up a bad `unit`.
  - The `unit` would point at a `release/live` that you do not have.
  - You must run `scripts/deploy.sh` again.
