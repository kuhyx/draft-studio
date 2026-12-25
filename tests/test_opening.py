"""POST /api/open and the POST twin of autosave: what the Flutter package calls."""

from __future__ import annotations

from typing import Any

import pytest

from tests.conftest import App
from tests.test_held import hold, saving

SEED = {
    "key": "some-app/mail_one",
    "kind": "mail",
    "to": "a@b.c",
    "subject": "S",
    "lang": "pl",
    "brief": "why",
    "text": "Hi \U0001f600",
}


def test_the_first_open_makes_an_editable_draft_from_the_seed(app: App) -> None:
    status, state = app.call("POST", "/api/open", SEED)
    assert status == 200
    meta = state["meta"]
    assert (state["text"], meta["to"], meta["subject"]) == ("Hi \U0001f600", "a@b.c", "S")
    assert (meta["lang"], meta["brief"], meta["phase"], meta["key"]) == ("pl", "why", "editing", SEED["key"])
    assert state["claude"] == [[0, 5]]  # UTF-16 units: the app wrote it, not kuhy
    assert app.call("POST", f"/api/drafts/{meta['id']}/approve", {"text": state["text"]})[0] == 200


def test_a_later_open_never_overwrites_kuhys_text(app: App) -> None:
    _, state = app.call("POST", "/api/open", SEED)
    did = state["meta"]["id"]
    app.call("POST", f"/api/drafts/{did}/save", {"text": "mine", "claude": [], "base": 1})
    _, again = app.call("POST", "/api/open", {**SEED, "text": "a newer app version", "to": "x@y.z"})
    assert (again["meta"]["id"], again["text"], again["meta"]["to"]) == (did, "mine", "a@b.c")
    assert len(app.store.list_drafts()) == 1


def test_a_trashed_draft_opens_fresh_and_an_empty_seed_is_fine(app: App) -> None:
    _, state = app.call("POST", "/api/open", {"key": "some-app/x", "kind": "text"})
    assert (state["text"], state["claude"], state["meta"]["phase"]) == ("", [], "editing")
    app.call("DELETE", f"/api/drafts/{state['meta']['id']}")
    _, fresh = app.call("POST", "/api/open", {"key": "some-app/x", "kind": "text"})
    assert fresh["meta"]["id"] != state["meta"]["id"]


@pytest.mark.parametrize(
    ("body", "code"),
    [
        ([1], "bad-key"),
        ({"kind": "mail"}, "bad-key"),
        ({**SEED, "key": "no-app"}, "bad-key"),
        ({**SEED, "kind": "x"}, "bad-kind"),
        ({**SEED, "text": 3}, "bad-open"),
    ],
)
def test_a_bad_open_makes_nothing(app: App, body: Any, code: str) -> None:
    assert app.call("POST", "/api/open", body) == (400, {"error": code})
    assert app.store.list_drafts() == []


def test_the_post_save_keeps_the_stale_check(app: App) -> None:
    _, state = app.call("POST", "/api/open", SEED)
    path = f"/api/drafts/{state['meta']['id']}/save"
    assert app.call("POST", path, {"text": "one", "base": 1})[0] == 200
    status, out = app.call("POST", path, {"text": "two", "base": 1})
    assert (status, out["error"], out["state"]["text"]) == (409, "stale", "one")
    assert app.call("GET", "/api/open")[0] == 404


def test_a_listed_draft_opens_by_its_id_and_goes_to_the_trash_by_post(app: App) -> None:
    _, made = app.call("POST", "/api/drafts", {"kind": "text"})
    status, state = app.call("POST", "/api/open", {"id": made["id"]})
    assert (status, state["meta"]["phase"], state["holds"]) == (200, "brief", [])
    assert app.call("POST", f"/api/drafts/{made['id']}/delete", {}) == (200, {"ok": True})
    assert app.call("POST", "/api/open", {"id": made["id"]}) == (404, {"error": "not-found"})
    assert app.store.list_drafts() == []


def test_an_open_names_the_answers_that_wait(app: App) -> None:
    saving(app)
    did, waiting = hold(app)
    assert app.call("POST", "/api/open", {"id": did})[1]["holds"] == [waiting["id"]]
