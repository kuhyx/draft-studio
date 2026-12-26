#!/bin/bash
# Build the browser demo for https://kuhy.duckdns.org/apps/draft-studio/.
# No server: app/lib/main_site.dart keeps the drafts in the visitor's browser.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly BASE=/apps/draft-studio/
readonly OUT="$PWD/build/site"
build="${DS_BUILD:-$(git rev-parse --short HEAD)}"
rm -rf "$OUT"
(cd app && flutter pub get --enforce-lockfile &&
    flutter build web --release --no-web-resources-cdn --no-wasm-dry-run -t lib/main_site.dart -o "$OUT")
# The app's own index.html and bootstrap name the server's root; the demo lives below it.
sed -i "s|<base href=\"/\">|<base href=\"$BASE\">|; s|__BUILD__|$build|g" "$OUT/index.html"
sed -i "s|'/canvaskit/'|'${BASE}canvaskit/'|; s|'/fonts/'|'${BASE}fonts/'|" "$OUT/flutter_bootstrap.js"
grep -q "<base href=\"$BASE\">" "$OUT/index.html"
grep -q "${BASE}canvaskit/" "$OUT/flutter_bootstrap.js"
# The page routes /d/?id=, so that path needs the same page; no service worker here.
mkdir -p "$OUT/d"
cp "$OUT/index.html" "$OUT/d/index.html"
rm -f "$OUT/sw.js"
# Flutter always ships flutter.js.map, and the publisher refuses maps.
rm -f "$OUT/flutter.js.map"
cp -R locales "$OUT/locales"
