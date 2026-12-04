"""`"device": "phone"` in real chromium: the page sees an iPhone (agent, touch, 390 CSS px), the PNG is 1170x2532."""

from __future__ import annotations

import pytest

from tests.capture_live.conftest import Rig, Site
from tests.capture_live.keep import asset
from tests.capture_live.pngread import decode

pytestmark = pytest.mark.chromium


@pytest.mark.parametrize(
    ("device", "seen", "size"),
    [("phone", "telefon 390", (1170, 2532)), (None, "komputer 1280", (2560, 1600))],
)
def test_the_page_sees_the_device_and_the_shot_has_its_size(
    site: Site, rig: Rig, device: str | None, seen: str, size: tuple[int, int]
) -> None:
    spec = {
        "url": f"{site.base}/device/screen.html",
        "name": "screen",
        "steps": [
            {"wait": seen},
            {"shot": {"name": f"screen-{device or 'desktop'}", "highlight": "Zgłoś prawo do tej firmy"}},
        ],
    } | ({"device": device} if device else {})
    status, body = rig.service.capture(rig.draft, spec)
    assert status == 200, body
    width, height, _, _ = decode(asset(rig, body["shots"][0]["asset"]))
    assert (width, height) == size


def test_the_desktop_agent_does_not_say_headless(site: Site, rig: Rig) -> None:
    """kuhy, 2026-12-04: panoramafirm.pl's bot wall refused the capture for its HeadlessChrome agent."""
    spec = {
        "url": f"{site.base}/device/agent.html",
        "name": "agent",
        "steps": [
            {"wait": "agent: zwykły Chrome"},
            {"shot": {"name": "agent", "highlight": "agent: zwykły Chrome"}},
        ],
    }
    status, body = rig.service.capture(rig.draft, spec)
    assert status == 200, body
