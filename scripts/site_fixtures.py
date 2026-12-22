"""Write web/src/site/generated.json: what the browser version copies from the Python, and cases to compare.

Run after changing prompts, claude.py, links.py, keepimg.py, proposals.py or the export style;
tests/test_site_fixtures.py fails while the file is out of date.
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from draft_studio import claude, export, keepimg, links, proposals, prompts, shotreq  # noqa: E402

OUT = ROOT / "web" / "src" / "site"
REWRITE_CASES = {
    "rewrite": ("", ""),
    "change": ("shorter", ""),
    "reviseByComment": ("warmer", "old one"),
    "reviseBetter": ("", "old one"),
}


def _tasks() -> dict[str, str]:
    """The task line of every call, taken from the argv CliClaude builds."""
    seen: list[str] = []

    def run(argv: list[str], **_: Any) -> Any:
        seen.append(argv[2].removeprefix("Task: ").split("\n\nDraft kind:")[0])
        out = {"lang": "en", "questions": [], "text": "", "subject": "", "answer": "", "replacement": ""}
        result = json.dumps([{"type": "result", "structured_output": out}])
        return subprocess.CompletedProcess(argv, 0, result, "")

    real, claude.subprocess.run = claude.subprocess.run, run
    try:
        cli = claude.CliClaude(Path("claude"))
        ctx = claude.Context("text", "en", "b", [], "t")
        cli.intake(ctx)
        cli.draft(ctx)
        cli.ask(ctx)
        for instruction, previous in REWRITE_CASES.values():
            cli.rewrite(
                claude.Context("text", "en", "b", [], "t", instruction=instruction, previous=previous)
            )
    finally:
        claude.subprocess.run = real
    return dict(zip(["intake", "draft", "ask", *REWRITE_CASES], seen, strict=True))


def _render_cases() -> list[dict[str, Any]]:
    cases: list[dict[str, Any]] = [
        {"kind": "text", "lang": "", "brief": "A note", "intake": [], "text": ""},
        {
            "kind": "mail",
            "lang": "pl",
            "brief": "Zapytaj o termin",
            "intake": [{"q": "Do kogo?", "a": "Do Ani"}],
            "text": "Cześć Aniu,\nczy piątek pasuje?",
            "subject": "Termin",
            "sel": [12, 20],
            "instruction": "uprzejmiej",
            "previous": "czy sobota?",
            "assets": ["a-1.png"],
        },
    ]
    for case in cases:
        kw = dict(case)
        kw["assets"] = tuple(kw.get("assets", ()))
        if "sel" in kw:
            kw["sel"] = tuple(kw["sel"])
        case["out"] = claude.Context(**kw).render()
    return cases


def _strip_cases() -> list[dict[str, Any]]:
    inputs = [
        ("Keep ![](assets/a.png) this", ["a.png"], ""),
        ("Intro\n\n![x](assets/TODO-1.png)\n\nOutro", [], ""),
        ("See [the guide](assets/nope.png) and ![](https://e.example/i.png), then go.", [], ""),
        ("- ![shot](https://e.example/i.png)\n- two", [], ""),
        ("Mine ![](https://e.example/mine.png) stays", [], "![](https://e.example/mine.png)"),
    ]
    out = []
    for text, stored, own in inputs:
        clean, cut = links.strip_invented(text, stored, own)
        out.append({"text": text, "stored": stored, "own": own, "out": [clean, cut]})
    return out


def _marker_cases() -> list[dict[str, Any]]:
    texts = ["One\n\n[[[IMG:a]]]\n\nTwo", "Step [[[IMG:b]]] here\n[[[IMG broken\nend"]
    return [{"text": t, "out": list(shotreq.substitute(t, {}))} for t in texts]


def _keep_cases() -> list[dict[str, Any]]:
    inputs = [
        ("New words", ["Old words\n\n![](assets/a.png)"], "shorter"),
        ("Step\n\n[[[IMG:s]]]\n\nDone", ["Step\n![](assets/a.png)\nDone", "x"], ""),
        ("Just text", ["![](assets/a.png)"], "remove the screenshot"),
        ("Tekst", ["![](assets/a.png)"], "usuń obraz"),
    ]
    out = []
    for answer, baselines, instruction in inputs:
        text, extra = keepimg.restore(answer, baselines, instruction, {})
        row = {"answer": answer, "baselines": baselines, "instruction": instruction}
        out.append({**row, "out": [text, extra]})
    return out


def _remap_cases() -> list[dict[str, Any]]:
    spans = [(0, 5), (8, 13), (20, 24)]
    listed = [
        {"id": i + 1, "from": a, "to": b, "replacement": "x", "rev": 1} for i, (a, b) in enumerate(spans)
    ]
    pairs = [
        ("Hello 👋 world, see you soon", "Hello 👋 world, see you very soon"),
        ("Hello 👋 world, see you soon", "Oh. Hello 👋 world, see you soon"),
        ("Hello 👋 world, see you soon", "Hello 🎉 world, see us soon"),
        ("aaaa bbbb cccc dddd eeee ffff", "aaaa bXbb cccc dddd eeYe ffff"),
    ]
    out = []
    for old, new in pairs:
        data = {"seq": 4, "list": listed, "gone": {}}
        out.append({"data": data, "old": old, "new": new, "out": proposals.remap(data, old, new)})
    return out


def _text(data: dict[str, Any]) -> str:
    return json.dumps(data, ensure_ascii=False, indent=1) + "\n"


def _text(data: dict[str, Any]) -> str:
    return json.dumps(data, ensure_ascii=False, indent=1) + "\n"


def build() -> dict[str, str]:
    """Each file's name and text: what the page ships, and the cases its test reads."""
    shipped = {
        "system": prompts.SYSTEM_PROMPT,
        "tasks": _tasks(),
        "schemas": {
            "intake": prompts.INTAKE_SCHEMA,
            "draft": prompts.DRAFT_SCHEMA,
            "ask": prompts.ASK_SCHEMA,
            "rewrite": prompts.REWRITE_SCHEMA,
        },
        "css": export.CSS,
    }
    cases = {
        "render": _render_cases(),
        "strip": _strip_cases(),
        "markers": _marker_cases(),
        "keep": _keep_cases(),
        "remap": _remap_cases(),
    }
    return {"generated.json": _text(shipped), "cases.json": _text(cases)}


if __name__ == "__main__":
    for name, content in build().items():
        (OUT / name).write_text(content, encoding="utf-8")
