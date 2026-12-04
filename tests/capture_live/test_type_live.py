"""A `type` step in real chromium: asked once, typed as real input (the page's own listener reacts),
the old value replaced, the form never submitted. A password field is never typed into either
(tests/test_capture_type.py): a page that shows one is a login page, refused before any step."""

from __future__ import annotations

from typing import Any

import pytest

from tests.capture_live.conftest import Rig, Site
from tests.capture_live.keep import asset

pytestmark = pytest.mark.chromium
SEARCH = "Wpisz nazwę firmy"


def spec(base: str, into: str, text: str = "Gabinet Kalisz") -> dict[str, Any]:
    return {
        "url": f"{base}/type/search.html",
        "name": "claim",
        "steps": [
            {"type": {"into": into, "text": text}},
            {"wait": "ul. Czaszkowska 12, Kalisz"},
            {"shot": {"name": "results", "highlight": "ul. Czaszkowska 12, Kalisz"}},
        ],
    }


def test_typing_is_asked_once_then_the_page_reacts_and_nothing_is_submitted(site: Site, rig: Rig) -> None:
    status, body = rig.service.capture(rig.draft, spec(site.base, SEARCH))
    assert status == 409 and body["request"]["reason"] == "input", body
    assert body["request"]["stepText"] == f"{SEARCH} ← „Gabinet Kalisz”"
    status, body = rig.service.grant(body["request"]["id"])
    assert status == 200 and [s["name"] for s in body["shots"]] == ["results"], body
    assert asset(rig, body["shots"][0]["asset"]).startswith(b"\x89PNG")
    assert site.writes["POST /type/claim"] == 0
    assert sum(n for k, n in site.writes.items() if not k.startswith("GET ")) == 0
