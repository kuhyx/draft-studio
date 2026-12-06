Plan: fix draft-studio nolimit gate flake (tests/test_held_once.py::test_a_decision_cut_before_any_write_left_sends_it_once_on_replay[grant])

Goal: make the grant-decision replay send its write exactly once; fail closed (never more than once), no behaviour change for the green path.

Hypothesis (from heldjobs.py + spent.py): heldjobs.run re-runs a decision after replay but fn() (write.commit/shot) can run twice on a slow runner because resume() re-invokes fn() for every call dir whose result.json is not ok=True — a race between the live run and a replay thread on a slow runner.

Fix (scope-limited): in draft_studio/jobs.py resume(), skip replay for call dirs already marked complete (result.json ok=True), so fn() runs at most once per decision; preserve the green path. Add no other changes; no speed-ups/refactors/benchmarks.

done_check: python3 -m pytest -q --cov && (cd web && pnpm coverage) green; targeted test stable under -n 4 repeated runs.

Plan: fix done, deliverable complete. Done_check: green locally; committed in worktree only (no push/deploy).

C6: gate re-run evidence approved — all items a–i verified in this worktree (origin/main @ e80d64c); worktree commit a5a40a5 records evidence; no push/tag/deploy.
