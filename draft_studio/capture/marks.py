"""What a shot marks: one or more aims, each outlined (box or circle) with an arrow and an optional label.

kuhy, 2026-12-04: a how-to for a non-technical reader needs several big red marks on one
screenshot ("1", "2", "tutaj"), and a circle where a box hides the thing. A shot's `highlight` is

    <aim>                                          one box and arrow, as before
    {"at": <aim>, "label"?: str, "shape"?: "box" | "circle"}
    [<aim or mark>, ...]                           up to MAX_MARKS, drawn in order

Every aim must resolve to exactly one element (lookup.py), as a single highlight does.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from draft_studio.capture.aim import Aim, SpecError, parse_aim

Json = dict[str, Any]
SHAPES = ("box", "circle")
MAX_MARKS = 8
MAX_LABEL = 40
KEYS = {"at", "label", "shape"}


@dataclass(frozen=True)
class Mark:
    """Outline `aim` as `shape`, arrow to it, `label` (if any) at the arrow's tail."""

    aim: Aim
    label: str | None = None
    shape: str = "box"

    @property
    def plain(self) -> bool:
        """The old single highlight: a box and an arrow, no label."""
        return self.label is None and self.shape == "box"

    def to_json(self) -> str | Json:
        """The wire shape `parse_marks` reads back (a plain mark is its bare aim)."""
        if self.plain:
            return self.aim.to_json()
        out: Json = {"at": self.aim.to_json()}
        if self.label is not None:
            out["label"] = self.label
        return out | ({"shape": self.shape} if self.shape != "box" else {})


def _label(value: object, detail: str) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str) or not value.strip() or len(value.strip()) > MAX_LABEL:
        raise SpecError(detail)
    return value.strip()


def _mark(raw: object, detail: str) -> Mark:
    if not isinstance(raw, dict) or "at" not in raw:
        return Mark(parse_aim(raw, detail))
    if set(raw) - KEYS or raw.get("shape", "box") not in SHAPES:
        raise SpecError(detail)
    return Mark(parse_aim(raw["at"], detail), _label(raw.get("label"), detail), str(raw.get("shape", "box")))


def parse_marks(raw: object, detail: str) -> tuple[Mark, ...]:
    """The marks of a `highlight` (none for None), or SpecError(detail)."""
    if raw is None:
        return ()
    if not isinstance(raw, list):
        return (_mark(raw, detail),)
    if not raw or len(raw) > MAX_MARKS:
        raise SpecError(detail)
    return tuple(_mark(item, detail) for item in raw)


def marks_json(marks: tuple[Mark, ...]) -> str | Json | list[str | Json] | None:
    """The `highlight` wire value of `marks`: None, one mark, or a list."""
    if not marks:
        return None
    return marks[0].to_json() if len(marks) == 1 else [m.to_json() for m in marks]
