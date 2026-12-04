"""Per-run tokens in a request URL, which a grant or a denial does not compare (kuhy, 2026-12-04).

Google's batchexecute writes carry a session id and a request counter in the query
(`.../data/batchexecute?rpcids=cDRQgf&f.sid=-548...&_reqid=143387&rt=c`) that change on every
page load. A grant names its request by method and URL, so the re-run a grant starts sent the
same lookup with a new `f.sid`/`_reqid`, missed the grant and asked again: the walk could never
get past it. `shape` masks only the values of the query keys named in VOLATILE; the method,
origin, path, every other key and value, and the order all still have to match, and a key's
presence is compared too. The guard still refuses everything nothing granted (policy.py unchanged).
"""

from __future__ import annotations

from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

Request = tuple[str, str]
# f.sid: Google's per-load session id; _reqid: its per-request counter; zx: its cache-buster.
VOLATILE = frozenset({"f.sid", "_reqid", "zx"})


def shape(request: Request) -> Request:
    """`request` with the value of every VOLATILE query key masked as "*"."""
    method, url = request
    parts = urlsplit(url)
    pairs = parse_qsl(parts.query, keep_blank_values=True)
    if not any(k in VOLATILE for k, _ in pairs):
        return request
    query = urlencode([(k, "*" if k in VOLATILE else v) for k, v in pairs], safe="*")
    return method, urlunsplit(parts._replace(query=query))


def same(a: Request, b: Request) -> bool:
    """Whether `a` and `b` are one request but for their per-run tokens."""
    return a == b or shape(a) == shape(b)
