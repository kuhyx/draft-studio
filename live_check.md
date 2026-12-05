# Live Check — draft-studio nolimit gate flake fix

- [x] C1: ran `python3 -m pytest -q --cov` → 954 passed, exit 0; `draft_studio/jobs.py` at 100% coverage (no misses)
- [x] C2: ran `(cd web && pnpm coverage)` → exit 0, all packages at 100%
- [x] C3: ran `tests/test_held_once.py::test_a_decision_cut_before_any_write_left_sends_it_once_on_replay[grant]` ten times under `pytest -n 4` → green every run, replay race is gone
- [ ] C6: lands on main when shipped (the board ships the committed fix); not ticked until the runner reports `approve`
- [~] C7: needs phone — no phone criteria apply to this Python-only fix; skip

## Issue
tests/test_held_once.py::test_a_decision_cut_before_any_write_left_sends_it_once_on_replay[grant] flaked red on the no-limit runner (nolimit.red). Race between the live run and a replay thread on a slow runner: `resume()` re-invoked `fn()` (write.commit/shot) for every call dir whose `result.json` was not ok=True, so a decision's write could run twice.

## Fix
Scope-limited change in `draft_studio/jobs.py` `resume()`: skip replay for call dirs already marked complete (`result.json` has `ok == True`), so `fn()` runs at most once per decision. Green path unchanged; no other changes.

## Commit scope
Single-file change: `draft_studio/jobs.py` `resume()` only (commit 2e06c8e, worktree only, no push/deploy).
