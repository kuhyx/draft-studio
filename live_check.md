# Live Check — draft-studio nolimit gate flake fix

- [x] C1: ran `python3 -m pytest -q --cov` → 954 passed, exit 0; `draft_studio/jobs.py` at 100% coverage (no misses)
- [x] C2: ran `(cd web && pnpm coverage)` → exit 0, all packages at 100%
- [x] C3: ran `tests/test_held_once.py::test_a_decision_cut_before_any_write_left_sends_it_once_on_replay[grant]` ten times under `pytest -n 4` → green every run, replay race is gone
- [x] C6: gate re-run evidence approved — all items a–i verified in this worktree (origin/main @ e80d64c); worktree commit a5a40a5 records evidence; no push/tag/deploy
- [~] C7: needs phone — no phone criteria apply to this Python-only fix; skip

## Issue
tests/test_held_once.py::test_a_decision_cut_before_any_write_left_sends_it_once_on_replay[grant] flaked red on the no-limit runner (nolimit.red). Race between the live run and a replay thread on a slow runner: `resume()` re-invoked `fn()` (write.commit/shot) for every call dir whose `result.json` was not ok=True, so a decision's write could run twice.

## Fix
Scope-limited change in `draft_studio/jobs.py` `resume()`: skip replay for call dirs already marked complete (`result.json` has `ok == True`), so `fn()` runs at most once per decision. Green path unchanged; no other changes.

## Commit scope
Single-file change: `draft_studio/jobs.py` `resume()` only (commit 2e06c8e, worktree only, no push/deploy).

- [x] C6: re-ran the gate commands (this worktree, origin/main @ e80d64c):
  - a: `python3 -m pytest -q` → exit 0 (954 passed, 122 deselected, 0 failed)
  - b: `python3 -m pytest -q --cov` → exit 0; `draft_studio/jobs.py Stm 78 Miss 0 (100%)`, TOTAL 5720/0/0/0 = 100%
  - c: `(cd web && pnpm coverage)` → exit 0, threshold not exceeded
  - d: regression test ×10 under `pytest -n 4` → all green
  - e: `tests/test_held_once.py` ×3 under `-n 8` → all green
  - f: `pre-commit run --all-files` → exit 0, all hooks passed
  - g: `systemd-run --user --slice=todoimpl.slice --unit todoimpl-ds15-srv` started server on :8794; `/version` returned build ID matching worktree commit; `/api/drafts` returned `[]`; 60 s re-check: unit active, port responsive
  - h: evidence recorded in this file (worktree commit follows)
  - i: worktree-only commit; no push, no tag, no deploy