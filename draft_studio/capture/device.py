"""The screen a capture runs on: the desktop of before, or a phone (kuhy, 2026-12-04).

A how-to for a reader on an iPhone needs the page as her phone shows it: the
mobile layout (narrow viewport, touch, an iPhone user agent, so a site that
sniffs it serves its phone page) at the iPhone's pixel ratio. A spec's
`"device": "phone"` picks it; every page tab gets it when it attaches, before
it runs anything (arm.py), and again when it is followed (tabs.py).
"""

from __future__ import annotations

from dataclasses import dataclass

from draft_studio.capture.cdp import Cdp

IPHONE_UA = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 "
    "(KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"
)


@dataclass(frozen=True)
class Device:
    """A viewport in CSS px, its pixel ratio, and (a phone) touch plus a user agent."""

    width: int
    height: int
    scale: int
    mobile: bool = False
    agent: str | None = None
    platform: str = ""


# Desktop: 1280x800 CSS px at scale 2, a 2560x1600 PNG. The PDF export scales a screenshot down to
# the A4 text width; on a phone kuhy's reader zooms in, and at scale 1 the panel's 12-14 px labels
# blur into unreadable smears. Phone: an iPhone 13/14 (390x844 at 3), a 1170x2532 PNG.
DESKTOP = Device(1280, 800, 2)
PHONE = Device(390, 844, 3, mobile=True, agent=IPHONE_UA, platform="iPhone")
DEVICES = {"desktop": DESKTOP, "phone": PHONE}


def dress(cdp: Cdp, session: str, device: Device, *, wait: bool) -> None:
    """Put `device` on the tab of `session`; `wait`: answered calls, else sends (a paused new tab)."""
    send = cdp.call if wait else cdp.send
    send(
        "Emulation.setDeviceMetricsOverride",
        session,
        width=device.width,
        height=device.height,
        deviceScaleFactor=device.scale,
        mobile=device.mobile,
    )
    if device.agent:
        send("Emulation.setTouchEmulationEnabled", session, enabled=True, maxTouchPoints=5)
        send("Emulation.setUserAgentOverride", session, userAgent=device.agent, platform=device.platform)
