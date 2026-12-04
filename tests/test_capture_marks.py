"""Several labelled marks on one shot (marks.py): parsed, round-tripped, all resolved, then drawn at once."""

from __future__ import annotations

from typing import Any

import pytest

from draft_studio.capture import errors
from draft_studio.capture.aim import Aim, SpecError
from draft_studio.capture.marks import MAX_MARKS, Mark, parse_marks
from draft_studio.capture.policy import Target
from draft_studio.capture.runner import run_all
from draft_studio.capture.spec import parse
from tests.capture_fakes import FakeCdp, FakePage, expr_key
from tests.test_capture_page import ready_page

U = "https://www.example/firma"
MARKS = [
    {"at": "Edytuj profil", "label": "1"},
    {"at": {"text": "Zdjęcia", "within": "Menu"}, "label": "2 tutaj", "shape": "circle"},
    "Zapisz",
]


def shot(highlight: object) -> Any:
    return parse({"url": U, "name": "n", "steps": [{"shot": {"name": "profil", "highlight": highlight}}]})


def test_marks_parse_and_round_trip() -> None:
    step = shot(MARKS).steps[0]
    assert step.marks == (
        Mark(Aim("Edytuj profil"), "1"),
        Mark(Aim("Zdjęcia", within="Menu"), "2 tutaj", "circle"),
        Mark(Aim("Zapisz")),
    )
    assert step.aim == Aim("Edytuj profil")  # what already.py checks the goal by
    assert step.to_json()["shot"]["highlight"] == MARKS
    assert parse(shot(MARKS).to_json()) == shot(MARKS)


def test_one_plain_highlight_stays_the_old_step() -> None:
    for raw in ("Zapisz", ["Zapisz"], {"at": "Zapisz"}):
        step = shot(raw).steps[0]
        assert (step.aim, step.marks) == (Aim("Zapisz"), ())
        assert step.to_json()["shot"]["highlight"] == "Zapisz"
    one = shot({"at": "Zapisz", "shape": "circle"}).steps[0]
    assert one.to_json()["shot"]["highlight"] == {"at": "Zapisz", "shape": "circle"}


@pytest.mark.parametrize(
    "raw",
    [
        [],
        ["Zapisz"] * (MAX_MARKS + 1),
        {"at": "Zapisz", "shape": "arrow"},
        {"at": "Zapisz", "label": " "},
        {"at": "Zapisz", "label": "x" * 41},
        {"at": "Zapisz", "label": 1},
        {"at": "Zapisz", "colour": "blue"},
        [{"at": ""}],
    ],
)
def test_bad_marks_are_named(raw: object) -> None:
    with pytest.raises(SpecError) as err:
        parse_marks(raw, "step-3")
    assert err.value.detail == "step-3"


def test_every_mark_is_resolved_then_all_are_drawn_in_one_overlay() -> None:
    page = FakePage(["Edytuj profil", "Zapisz"], scopes={"Menu": ["Zdjęcia"]})
    assert [name for name, _ in run_all(page, shot(MARKS))] == ["profil"]
    drawn = [("Edytuj profil", "1", "box"), ("Zdjęcia", "2 tutaj", "circle"), ("Zapisz", None, "box")]
    assert page.calls[-3:] == [("mark", drawn), ("shot",), ("clear",)]


def test_a_missing_mark_fails_the_shot_before_anything_is_drawn() -> None:
    page = FakePage(["Edytuj profil"], scopes={"Menu": ["Zdjęcia"]})
    with pytest.raises(errors.NoTarget) as err:
        run_all(page, shot(MARKS))
    assert err.value.extra["text"] == "Zapisz" and err.value.extra["step"] == 0
    assert not [c for c in page.calls if c[0] in ("mark", "shot")]


def test_cdp_mark_sends_each_ref_label_and_shape() -> None:
    cdp = FakeCdp()
    page = ready_page(cdp)
    seen: list[str] = []
    cdp.answers["Runtime.evaluate"] = lambda p: seen.append(expr_key(p)) or {"result": {"value": True}}
    marks = [
        (Target(ref=2, tag="a"), Mark(Aim("a"), "1")),
        (Target(ref=5, tag="b"), Mark(Aim("b"), None, "circle")),
    ]
    assert page.mark(marks) is True
    assert seen == [
        '__ds.mark([{"ref": 2, "label": "1", "shape": "box"}, {"ref": 5, "label": null, "shape": "circle"}])'
    ]
