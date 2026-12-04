"""Where arrows and labels go, in real chromium (script_mark.py `place`, kuhy 2026-12-04: "lets not be sloppy").

Two marks just above and below the viewport's middle used to get arrows from opposite sides that
crossed; a label next to a button used to land on the consent text above it. The overlay's own
SVG is read back: arrows as segments, labels as rectangles, the page's text as client rects.
"""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

import pytest

from draft_studio.capture.aim import parse_aim
from draft_studio.capture.browser import Chromium
from draft_studio.capture.marks import Mark
from tests.capture_live.conftest import CAPTURE_TIMEOUT, Rig, Site
from tests.e2e.launch import chromium

pytestmark = pytest.mark.chromium

Box = tuple[float, float, float, float]  # left, top, right, bottom

READ = r"""(() => {
  const svg = document.querySelector('[data-ds-overlay]'), num = (n, k) => +n.getAttribute(k);
  const box = (r) => [num(r, 'x'), num(r, 'y'), num(r, 'x') + num(r, 'width'), num(r, 'y') + num(r, 'height')];
  const text = [], range = document.createRange();
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let n = walk.nextNode(); n; n = walk.nextNode()) {
    if (!n.data.trim()) continue;
    range.selectNodeContents(n);
    for (const r of range.getClientRects()) text.push([r.left, r.top, r.right, r.bottom]);
  }
  return {
    // tail to the arrowhead's point (a polygon's first point), the whole drawn arrow
    arrows: [...svg.querySelectorAll('line')].map((l, i) => [num(l, 'x1'), num(l, 'y1'),
      ...svg.querySelectorAll('polygon')[i].getAttribute('points').split(' ')[0].split(',').map(Number)]),
    labels: [...svg.querySelectorAll('rect')].filter((r) => r.getAttribute('fill') !== 'none').map(box),
    outlines: [...svg.querySelectorAll('rect')].filter((r) => r.getAttribute('fill') === 'none').map(box),
    text,
  };
})()"""


@pytest.fixture
def page(rig: Rig) -> Iterator[Any]:
    with Chromium(rig.profile, binary=chromium(), timeout=CAPTURE_TIMEOUT).open() as opened:
        yield opened


def drawn(page: Any, url: str, marks: list[tuple[str, str]]) -> dict[str, Any]:
    page.goto(url)
    targets = [(page.find(parse_aim(at, "at"))[0], Mark(parse_aim(at, "at"), label)) for at, label in marks]
    assert page.mark(targets)
    out: dict[str, Any] = page.js(READ)
    return out


def crosses(a: list[float], b: list[float]) -> bool:
    def side(u: tuple[float, float], v: tuple[float, float], w: tuple[float, float]) -> float:
        return (v[0] - u[0]) * (w[1] - u[1]) - (v[1] - u[1]) * (w[0] - u[0])

    p, q, r, s = (a[0], a[1]), (a[2], a[3]), (b[0], b[1]), (b[2], b[3])
    return side(p, q, r) * side(p, q, s) < 0 and side(r, s, p) * side(r, s, q) < 0


def apart(a: list[float], b: list[float]) -> float:
    """The least distance between two segments that do not cross (an end to the other segment)."""

    def gap(p: tuple[float, float], u: tuple[float, float], v: tuple[float, float]) -> float:
        vx, vy = v[0] - u[0], v[1] - u[1]
        k = min(max(((p[0] - u[0]) * vx + (p[1] - u[1]) * vy) / ((vx * vx + vy * vy) or 1), 0), 1)
        return float(((p[0] - u[0] - k * vx) ** 2 + (p[1] - u[1] - k * vy) ** 2) ** 0.5)

    p, q, r, s = (a[0], a[1]), (a[2], a[3]), (b[0], b[1]), (b[2], b[3])
    return min(gap(p, r, s), gap(q, r, s), gap(r, p, q), gap(s, p, q))


def overlap(a: Box | list[float], b: Box | list[float]) -> float:
    return max(0.0, min(a[2], b[2]) - max(a[0], b[0])) * max(0.0, min(a[3], b[3]) - max(a[1], b[1]))


def test_two_marks_beside_the_middle_get_arrows_that_do_not_cross(site: Site, page: Any) -> None:
    out = drawn(
        page,
        f"{site.base}/marks/crossing.html",
        [("an…@gmail.com", "czy to Pani e-mail?"), ("Poproś o dostęp", "tylko jeśli to nie Pani e-mail")],
    )
    (one, two), labels = out["arrows"], out["labels"]
    assert not crosses(one, two) and apart(one, two) >= 20  # heads meeting at one point read as a cross
    assert overlap(labels[0], labels[1]) == 0
    for label in labels:  # no label on either outline
        assert all(overlap(label, outline) == 0 for outline in out["outlines"])


def test_a_label_by_a_button_keeps_off_the_text_around_it(site: Site, page: Any) -> None:
    out = drawn(page, f"{site.base}/marks/dense.html", [("Sprawdź przed wysłaniem", "na końcu kliknąć")])
    (label,) = out["labels"]
    assert sum(overlap(label, t) for t in out["text"]) == 0
    assert label[0] >= 0 and label[2] <= 1280 and label[1] >= 0 and label[3] <= 800


def test_a_lone_mark_with_room_keeps_the_old_arrow(site: Site, page: Any) -> None:
    out = drawn(page, f"{site.base}/marks/profile.html", [("Edytuj profil", "1")])
    ((x1, y1, x2, y2),), (label,) = out["arrows"], out["labels"]
    assert x1 > x2 and y1 > y2  # from right-below the box, towards the viewport's middle
    assert label[0] == pytest.approx(x1) and label[1] == pytest.approx(y1)  # the label hangs off the tail
