"""A build that did not run must never go live (2026-12-24: a queued build left an empty dist live for 8 min)."""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

DEPLOY = Path(__file__).parents[1] / "scripts" / "deploy.sh"


def test_a_build_still_in_the_queue_leaves_the_live_page_alone(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    web = repo / "web"
    (web / "dist.old").mkdir(parents=True)
    (web / "dist").symlink_to("dist.old")
    (repo / "scripts").mkdir()
    (repo / "scripts" / "build.sh").write_text("exit 75\n")
    env = {**os.environ, "DS_REPO": str(repo), "DS_WEB": str(web), "DS_BUILD": "new", "DS_NO_PULL": "1"}
    env |= {"DS_UNIT": "draft-studio-none.service", "DS_PORT": "1"}
    env.pop("DS_DIST_SRC", None)

    run = subprocess.run(["bash", DEPLOY], env=env, capture_output=True, text=True, timeout=20, check=False)

    assert run.returncode == 75, run.stderr
    assert (web / "dist").readlink() == Path("dist.old")
    assert not (web / "dist.new").exists()
