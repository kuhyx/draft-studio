"""Several labelled marks in real chromium: a box and a circle, each with its arrow and label badge."""

from __future__ import annotations

import pytest

from tests.capture_live.conftest import Rig, Site
from tests.capture_live.keep import asset
from tests.capture_live.test_walk_live import framed, red, share

pytestmark = pytest.mark.chromium


def test_a_box_and_a_circle_each_get_an_arrow_and_a_label(site: Site, rig: Rig) -> None:
    marks = [{"at": "Edytuj profil", "label": "1"}, {"at": "Zdjęcia", "label": "2", "shape": "circle"}]
    spec = {
        "url": f"{site.base}/marks/profile.html",
        "name": "profile",
        "steps": [{"shot": {"name": "profile-marks", "highlight": marks}}],
    }
    status, body = rig.service.capture(rig.draft, spec)
    assert status == 200, body
    png = asset(rig, body["shots"][0]["asset"])
    assert framed(png, (100, 100, 300, 140)) > 1500  # the box around „Edytuj profil”
    # the circle: red on the ellipse left and right of „Zdjęcia”, none inside the button
    assert share(png, (860, 500, 905, 540), red) > 200 and share(png, (1055, 500, 1100, 540), red) > 200
    assert share(png, (910, 505, 1050, 535), red) == 0
    # the badges: solid red blocks at the arrows' tails (right-below the box, left-above the circle)
    assert share(png, (414, 254, 440, 270), red) > 500
    assert share(png, (700, 330, 790, 400), red) > 1500
