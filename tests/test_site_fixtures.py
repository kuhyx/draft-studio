"""The browser version's copy of the prompts and comparison cases matches the Python."""

from __future__ import annotations

import runpy
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def test_generated_files_are_current() -> None:
    script = runpy.run_path(str(ROOT / "scripts" / "site_fixtures.py"), run_name="site_fixtures")
    for name, content in script["build"]().items():
        assert (script["OUT"] / name).read_text(encoding="utf-8") == content, "run scripts/site_fixtures.py"
