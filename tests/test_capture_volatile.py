"""Per-run URL tokens (volatile.py, kuhy 2026-12-04): a grant still matches when Google's f.sid/_reqid change."""

from __future__ import annotations

from draft_studio.capture import spent
from draft_studio.capture.guard import Guard
from draft_studio.capture.spec import Grant
from draft_studio.capture.volatile import same, shape
from tests.capture_fakes import FakeCdp, paused

BX = "https://business.google.com/_/GeoMerchantFrontendSignupUi/data/batchexecute"
RUN1 = f"{BX}?rpcids=cDRQgf&source-path=%2Fcreate&f.sid=-5481698518004436257&hl=pl&_reqid=143387&rt=c"
RUN2 = f"{BX}?rpcids=cDRQgf&source-path=%2Fcreate&f.sid=4111324470262907483&hl=pl&_reqid=143407&rt=c"


def test_only_the_named_tokens_are_masked() -> None:
    assert same(("POST", RUN1), ("POST", RUN2))
    assert shape(("POST", RUN1)) == shape(("POST", RUN2)) != ("POST", RUN1)
    assert not same(("POST", RUN1), ("POST", RUN2.replace("cDRQgf", "xYz")))  # another call
    assert not same(("POST", RUN1), ("POST", RUN2.replace("rt=c", "rt=j")))
    assert not same(("POST", RUN1), ("PUT", RUN2))
    assert not same(("POST", RUN1), ("POST", RUN2.replace("&hl=pl", "")))  # a key gone
    assert not same(("POST", RUN1), ("POST", RUN2.replace("business.google.com", "evil.example")))
    plain = ("POST", "https://x.example/api?id=5")
    assert shape(plain) == plain and not same(plain, ("POST", "https://x.example/api?id=6"))


def verdicts(cdp: FakeCdp) -> list[str]:
    return [m for m, _, _ in cdp.sent if m.startswith("Fetch.")]


def test_the_guard_lets_the_granted_call_through_with_new_tokens_once() -> None:
    cdp = FakeCdp()
    guard = Guard(cdp, cdp.clock)
    guard.begin([("POST", RUN1)])
    guard.handle(paused("POST", RUN2, rid="a"))
    guard.handle(paused("POST", RUN2.replace("_reqid=143407", "_reqid=243407"), rid="b"))  # spent: once
    guard.handle(paused("POST", RUN2.replace("cDRQgf", "xYz"), rid="c"))
    assert verdicts(cdp) == ["Fetch.continueRequest", "Fetch.failRequest", "Fetch.failRequest"]
    assert len(guard.end()) == 2


def test_a_replay_drops_a_grant_sent_with_other_tokens() -> None:
    grant = Grant(0, click=False, requests=(("POST", RUN1), ("POST", "https://x.example/a")))
    assert spent.without(grant, [("POST", RUN2)]).requests == (("POST", "https://x.example/a"),)
