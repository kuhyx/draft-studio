"""Positions of a selection count UTF-16 units, as the editors send them."""

from __future__ import annotations

import pytest

from draft_studio.apiutil import ApiError, _span


def test_a_selection_up_to_the_end_of_a_text_with_an_emoji() -> None:
    assert _span({"text": "Hi 😀", "from": 0, "to": 5}) == ("Hi 😀", 0, 5)


@pytest.mark.parametrize(("start", "end"), [(0, 6), (3, 2), (-1, 2), ("0", 2)])
def test_a_selection_outside_the_text_is_refused(start: object, end: object) -> None:
    with pytest.raises(ApiError) as caught:
        _span({"text": "Hi 😀", "from": start, "to": end})
    assert caught.value.code == "bad-span"
