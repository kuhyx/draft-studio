"""The `type` step: parsed and round-tripped, asked once like a click on a field, never into a password."""

from __future__ import annotations

import base64
from typing import Any

import pytest

from draft_studio.capture import errors
from draft_studio.capture.aim import Aim
from draft_studio.capture.policy import Target
from draft_studio.capture.runner import run_all
from draft_studio.capture.spec import Denial, Grant, SpecError, Step, parse
from tests.capture_fakes import FakeCdp, FakePage, expr_key, paused
from tests.test_capture_page import ready_page

U = "https://business.example/add"
SEARCH = "Wpisz nazwę firmy"
QUERY = "Gabinet Psychologiczny Kalisz"
SUGGEST = ("POST", "https://business.example/api/suggest")
FIELD = Target(ref=4, tag="input", text=SEARCH, field=True)


def walk() -> Any:
    return parse(
        {
            "url": U,
            "name": "claim",
            "steps": [
                {"type": {"into": SEARCH, "text": f"  {QUERY} "}},
                {"wait": "Czaszkowska"},
                {"shot": {"name": "results", "highlight": "Czaszkowska"}},
            ],
        }
    )


def page() -> FakePage:
    fake = FakePage([SEARCH, "Czaszkowska"])
    fake.fields = {SEARCH: "field"}
    return fake


def test_a_type_step_parses_and_round_trips() -> None:
    spec = walk()
    step = spec.steps[0]
    assert step == Step("type", f"{SEARCH} ← „{QUERY}”", aim=Aim(SEARCH), typed=QUERY)
    assert step.to_json() == {"type": {"into": SEARCH, "text": QUERY}}
    assert parse(spec.to_json()) == spec
    scoped = {"type": {"into": {"text": "Szukaj", "within": "Nagłówek"}, "text": "x"}}
    assert parse({"url": U, "name": "n", "steps": [scoped]}).steps[0].to_json() == scoped


@pytest.mark.parametrize(
    "raw",
    [
        {"type": "Szukaj"},
        {"type": {"into": "Szukaj"}},
        {"type": {"into": "Szukaj", "text": "  "}},
        {"type": {"into": "Szukaj", "text": "x" * 201}},
        {"type": {"into": "Szukaj", "text": 5}},
        {"type": {"into": "", "text": "x"}},
        {"type": {"into": "Szukaj", "text": "x", "enter": True}},
    ],
)
def test_bad_type_steps_are_named(raw: object) -> None:
    with pytest.raises(SpecError) as err:
        parse({"url": U, "name": "n", "steps": [{"wait": "a"}, raw]})
    assert err.value.detail == "step-1"


def test_typing_is_asked_once_then_types_and_shoots() -> None:
    fake = page()
    with pytest.raises(errors.NeedsPermission) as err:
        run_all(fake, walk(), [])
    assert (err.value.step, err.value.reason, err.value.blocked) == (0, "input", [])
    assert not [c for c in fake.calls if c[0] == "type"]
    fake = page()
    shots = run_all(fake, walk(), [Grant(0, click=True)])
    assert [name for name, _ in shots] == ["results"]
    assert ("type", SEARCH, QUERY, []) in fake.calls
    assert ("highlight", "Czaszkowska") in fake.calls


def test_a_write_the_typing_sends_is_asked_like_a_clicks() -> None:
    fake = page()
    fake.effects[f"type:{QUERY}"] = [SUGGEST]
    with pytest.raises(errors.NeedsPermission) as err:
        run_all(fake, walk(), [Grant(0, click=True)])
    assert (err.value.reason, err.value.blocked) == ("request", [SUGGEST])
    fake.effects[f"type:{QUERY}"] = [SUGGEST]
    shots = run_all(fake, walk(), [Grant(0, click=True, requests=(SUGGEST,))])
    assert [name for name, _ in shots] == ["results"]


def test_a_denied_type_step_ends_the_walk_with_the_field_outlined() -> None:
    fake = page()
    shots = run_all(fake, walk(), [], [Denial(0, click=True)])
    assert [name for name, _ in shots] == ["results"]
    assert ("highlight", SEARCH) in fake.calls and not [c for c in fake.calls if c[0] == "type"]


@pytest.mark.parametrize(("kind", "why"), [("secret", "secret"), (None, "not-a-field")])
def test_never_types_into_a_password_or_a_non_field(kind: str | None, why: str) -> None:
    fake = page()
    fake.fields = {SEARCH: kind} if kind else {}
    with pytest.raises(errors.NotTypable) as err:
        run_all(fake, walk(), [Grant(0, click=True)])
    assert err.value.extra == {"step": 0, "text": SEARCH, "why": why}
    assert not [c for c in fake.calls if c[0] == "type"]


def test_cdp_type_focuses_inserts_text_and_reports_what_it_sent() -> None:
    cdp = FakeCdp()
    cdp_page = ready_page(cdp)
    script: dict[str, Any] = {"__ds.focus(4)": True, "__ds.takeSubmits()": ["http://x/f"]}

    def insert(p: dict[str, Any]) -> Any:
        cdp_page.guard.handle(paused("POST", "http://x/api", "r9"))
        return {}

    cdp.answers["Runtime.evaluate"] = lambda p: {"result": {"value": script.get(expr_key(p), "complete")}}
    cdp.answers["Input.insertText"] = insert
    cdp.answers["Page.captureScreenshot"] = {"data": base64.b64encode(b"\x89PNG").decode()}
    blocked = cdp_page.type(FIELD, QUERY, allowed=[])
    assert blocked == [("POST", "http://x/api"), ("SUBMIT", "http://x/f")]
    assert [p for m, _, p in cdp.sent if m == "Input.insertText"] == [{"text": QUERY}]
    exprs = [expr_key(p) for m, _, p in cdp.sent if m == "Runtime.evaluate"]
    assert "__ds.allow = false" in exprs and "__ds.allow = true" not in exprs  # typing never submits


def test_cdp_type_refuses_a_field_it_cannot_focus() -> None:
    cdp = FakeCdp()
    cdp_page = ready_page(cdp)
    cdp.answers["Runtime.evaluate"] = {"result": {"value": False}}
    with pytest.raises(errors.Covered):
        cdp_page.type(FIELD, QUERY, allowed=[])
    assert "Input.insertText" not in cdp.methods()
