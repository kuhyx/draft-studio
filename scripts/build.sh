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
    local build="${DS_BUILD:-}"
    [[ -n "$build" ]] || build="$(build_id)"
    rm -rf "$OUT"
    mkdir -p "$OUT"
    (cd "$REPO/server" && dart pub get --enforce-lockfile && dart compile exe bin/draft_studio.dart -o "$OUT/draft_studio")
    # Everything the page needs comes from this PC: no fonts or canvaskit from a CDN.
    (cd "$REPO/app" && flutter pub get --enforce-lockfile && flutter build web --release --no-web-resources-cdn)
    cp -R "$REPO/app/build/web" "$OUT/web"
    cp -R "$REPO/locales" "$OUT/locales"
    printf '%s\n' "$build" > "$OUT/web/build-id"
    echo "built $build"
}

main "$@"
