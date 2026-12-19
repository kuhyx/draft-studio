"""Undo brings back proposals a slip dropped (kuhy 2026-12-19: select all + backspace, or reject all).

Run: bash scripts/build.sh && .venv/bin/pytest -q -m e2e tests/e2e/test_undo_proposals.py
"""

from __future__ import annotations

import pytest

from tests.e2e.env import Env

pytestmark = pytest.mark.e2e
TEXT = "Hi there.\n\nalpha beta gamma end.\n\nfour five six seven."
HUNKS = "document.querySelectorAll('.cm-hunk').length"


@pytest.fixture
def draft(env: Env) -> str:
    did = str(env.post("/api/drafts", {"kind": "text"})["id"])
    env.post(f"/api/drafts/{did}/brief", {"brief": "A note [noq]"})
    env.post(f"/api/drafts/{did}", {"text": TEXT, "claude": []}, method="PUT")
    env.b.goto(f"{env.base}/d/?id={did}")
    env.b.wait("document.body.dataset.ready === '1' && !document.querySelector('#work').hidden")
    return did


def server_ids(env: Env, did: str) -> list[int]:
    return [p["id"] for p in env.api(f"/api/drafts/{did}")["proposals"]]


def reload(env: Env, did: str) -> None:
    env.b.goto(f"{env.base}/d/?id={did}")
    env.b.wait("document.body.dataset.ready === '1' && !document.querySelector('#work').hidden")


def test_select_all_backspace_then_undo_brings_every_proposal_back(env: Env, draft: str) -> None:
    env.propose("alpha beta gamma")
    env.propose("four five")
    ids = server_ids(env, draft)
    assert len(ids) == 2
    env.b.js("draftStudio.view.focus()")
    env.b.key("a", "KeyA", 65, modifiers=2)  # Ctrl+A
    env.b.key("Backspace", "Backspace", 8)
    env.b.wait(f"{HUNKS} === 0 && draftStudio.view.state.doc.length === 0", what="all gone")
    env.saved(draft)
    assert server_ids(env, draft) == []
    env.b.click("#undo")
    env.b.wait(f"draftStudio.view.state.doc.toString() === {TEXT!r}", what="text back")
    env.b.wait(f"{HUNKS} > 0", what="proposals back")
    env.saved(draft)
    assert server_ids(env, draft) == ids
    env.b.click("#redo")
    env.b.wait(f"{HUNKS} === 0", what="redo drops them again")
    env.saved(draft)
    assert server_ids(env, draft) == []
    env.b.click("#undo")
    env.b.wait(f"{HUNKS} > 0", what="undone once more")
    env.saved(draft)
    reload(env, draft)  # the server kept them, not only this tab
    env.b.wait(f"{HUNKS} > 0", what="proposals after reload")
    assert server_ids(env, draft) == ids


def test_reject_all_can_be_undone(env: Env, draft: str) -> None:
    env.propose("alpha beta gamma")
    env.propose("four five")
    ids = server_ids(env, draft)
    env.b.click(".reject-all")
    env.b.wait(f"{HUNKS} === 0", what="rejected")
    env.idle()
    assert server_ids(env, draft) == []
    env.b.click("#undo")
    env.b.wait(f"{HUNKS} > 0", what="proposals back")
    env.saved(draft)
    assert server_ids(env, draft) == ids
    assert env.doc() == TEXT
    reload(env, draft)
    env.b.wait(f"{HUNKS} > 0", what="proposals after reload")
    env.b.click(".accept-all")  # a revived proposal still resolves
    env.b.wait(f"{HUNKS} === 0", what="accepted")
    env.idle()
    assert server_ids(env, draft) == [] and env.api(f"/api/drafts/{draft}")["text"] != TEXT
