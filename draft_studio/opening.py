"""POST /api/open: another app opens its own draft by a key of its choosing (the `flutter/` package).

Body {"key", "kind", "to"?, "subject"?, "lang"?, "brief"?, "text"?}; answer: the draft state.

The first open makes the draft from those fields and starts it in `editing`: the app brought a finished
text, so there is no brief to answer. Every later open returns the draft as it is now and ignores the
fields: what kuhy wrote is never overwritten by a new app version. A draft in the trash is not live, so
opening its key makes a fresh one.

Body {"id"}: the draft itself, for one picked from the list; 404 when it is in the trash.

Both answers carry `holds`: the ids of the answers that wait on kuhy (heldapi.py) or for their
collection. The app asks for the held view only then: that one waits while a capture runs.
"""

from __future__ import annotations

import re
from typing import Any

from draft_studio.apiutil import ApiError, Json
from draft_studio.held import HeldStore
from draft_studio.proposals import width
from draft_studio.store import EDITING, KINDS, Store

# "<app>/<draft>", so two apps never meet on one key.
KEY = re.compile(r"^[a-z0-9_.-]{1,60}/[A-Za-z0-9_.-]{1,60}$")
FIELDS = ("to", "subject", "lang", "brief", "text")


def by_key(store: Store, key: str) -> str | None:
    """The id of the live draft opened under `key`."""
    return next((str(meta["id"]) for meta in store.list_drafts() if meta.get("key") == key), None)


def open_draft(store: Store, body: Any) -> Json:
    """The draft that `body` names by id or key, with its `holds`."""
    if isinstance(body, dict) and isinstance(body.get("id"), str):
        state = store.get(body["id"])
    else:
        state = _open_key(store, body)
    return {**state, "holds": [rec["id"] for rec in HeldStore(store).list(state["meta"]["id"])]}


def _open_key(store: Store, body: Any) -> Json:
    """The draft of `body["key"]`, made from the other fields when there is none yet."""
    if not isinstance(body, dict) or not KEY.match(str(body.get("key", ""))):
        raise ApiError(400, "bad-key")
    if body.get("kind") not in KINDS:
        raise ApiError(400, "bad-kind")
    fields = {name: body.get(name, "") for name in FIELDS}
    if not all(isinstance(value, str) for value in fields.values()):
        raise ApiError(400, "bad-open")
    with store._lock:  # two opens at once must not make two drafts
        draft_id = by_key(store, body["key"])
        if draft_id is None:
            draft_id = store.create(body["kind"])["id"]
            size = width(fields["text"])
            # The app's words, not kuhy's: they carry Claude's tint until he edits them.
            store.save(
                draft_id,
                {**fields, "claude": [[0, size]] if size else [], "toAuthor": "claude", "phase": EDITING},
            )
            store.update_meta(draft_id, key=body["key"])
        return store.get(draft_id)
