"""`"device": "phone"`: parsed, put on the driven tab and on every tab before it runs; desktop unchanged."""

from __future__ import annotations

from typing import Any

import pytest

from draft_studio.capture.aim import SpecError
from draft_studio.capture.arm import open_page
from draft_studio.capture.device import IPHONE_UA, PHONE
from draft_studio.capture.runner import run_all
from draft_studio.capture.spec import parse
from tests.capture_fakes import FakeCdp, FakePage
from tests.test_capture_arm import attach

U = "https://www.example/"


def spec(**extra: Any) -> Any:
    return parse({"url": U, "name": "n", "steps": [{"shot": {"name": "home"}}], **extra})


def test_device_parses_round_trips_and_defaults_to_desktop() -> None:
    assert spec().device == "desktop" and "device" not in spec().to_json()
    phone = spec(device="phone")
    assert phone.device == "phone" and phone.to_json()["device"] == "phone"
    assert parse(phone.to_json()) == phone
    for bad in ("tablet", 3, None):
        with pytest.raises(SpecError) as err:
            spec(device=bad)
        assert err.value.detail == "device"


def test_the_runner_switches_to_the_phone_before_it_opens_anything() -> None:
    page = FakePage([])
    run_all(page, spec(device="phone"))
    assert page.calls[:2] == [("emulate", "phone"), ("goto", U)]
    page = FakePage([])
    run_all(page, spec())
    assert ("emulate", "desktop") not in page.calls and page.calls[0] == ("goto", U)


def metrics(cdp: FakeCdp, session: str) -> list[tuple[str, dict[str, Any]]]:
    return [(m, p) for m, s, p in cdp.sent if s == session and m.startswith("Emulation.")]


def test_the_phone_goes_on_the_driven_tab_and_on_every_new_tab_before_it_runs() -> None:
    cdp = FakeCdp()
    cdp.answers["Target.createTarget"] = lambda p: (attach(cdp, "main", "t1", "page"), {"targetId": "t1"})[1]
    page = open_page(cdp, cdp.clock)
    page.emulate("phone")
    sent = dict(metrics(cdp, "main")[-3:])
    assert sent["Emulation.setDeviceMetricsOverride"] == {
        "width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": True
    }  # fmt: skip
    assert sent["Emulation.setUserAgentOverride"] == {"userAgent": IPHONE_UA, "platform": "iPhone"}
    assert sent["Emulation.setTouchEmulationEnabled"] == {"enabled": True, "maxTouchPoints": 5}
    attach(cdp, "s2", "t2", "page", parent="main")  # a tab a click opened: dressed, then let run
    on_new = [m for m, s, _ in cdp.sent if s == "s2"]
    assert (
        on_new[:3] == [m for m, _ in metrics(cdp, "s2")] and on_new[-1] == "Runtime.runIfWaitingForDebugger"
    )
    assert page.tabs.device == PHONE
