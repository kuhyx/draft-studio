#!/bin/bash
# Build the browser version for https://kuhy.duckdns.org/apps/draft-studio/.
# No Python server: web/src/site keeps the drafts in the visitor's browser.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ -d web/node_modules ]] || pnpm --dir web install --frozen-lockfile
rm -rf build/site
SITE_APP=1 pnpm --dir web exec astro build --outDir ../build/site
cp -r locales build/site/locales
