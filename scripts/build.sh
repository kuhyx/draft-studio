#!/bin/bash
# Build one release: the server as a single program, the Flutter page and the
# locales, side by side in one folder. The page is stamped with the git build
# id (short hash, plus -dirty for uncommitted changes); the server serves it at
# /version and open pages reload when it changes.
# Into release/dev, or DS_OUT (deploy.sh stages there); DS_BUILD overrides the id.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO
readonly OUT="${DS_OUT:-$REPO/release/dev}"

build_id() {
    local build
    build="$(git -C "$REPO" rev-parse --short HEAD)"
    if [[ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]]; then
        build="${build}-dirty"
    fi
    echo "$build"
}

main() {
    # The Python deploy.sh pulls and keeps running its old text: it asks for a web/dist.<id>
    # here and would then install a unit pointing at a release/live it never made. Stop it
    # before its swap.
    if [[ "$OUT" == */web/dist.* ]]; then
        echo "this deploy.sh is older than the checkout: run scripts/deploy.sh again" >&2
        exit 1
    fi
    local build="${DS_BUILD:-}"
    [[ -n "$build" ]] || build="$(build_id)"
    rm -rf "$OUT"
    mkdir -p "$OUT"
    (cd "$REPO/server" && dart pub get --enforce-lockfile && dart compile exe bin/draft_studio.dart -o "$OUT/draft_studio")
    # Everything the page needs comes from this PC: no fonts or canvaskit from a CDN.
    # The wasm dry run compiles the page a second time, for a hint only: 34 s instead of 22.
    (cd "$REPO/app" && flutter pub get --enforce-lockfile && flutter build web --release --no-web-resources-cdn --no-wasm-dry-run)
    cp -R "$REPO/app/build/web" "$OUT/web"
    cp -R "$REPO/locales" "$OUT/locales"
    printf '%s\n' "$build" > "$OUT/web/build-id"
    echo "built $build"
}

main "$@"
