#!/bin/bash

# ============================================================================
# One folder of the live tests (server/test/live): headless chromium or a
# throwaway systemd unit. In groups of files, each a call (and a build slot,
# under 60 s) of its own; the files of a group run side by side. Every group
# runs, exits 1 when one failed.
#   scripts/live.sh e2e|capture|deploy
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../server"
# A headless chromium still connects to X, and waited 92 s while X hung.
unset DISPLAY
readonly FOLDER="${1:-}"
case "$FOLDER" in
    e2e)
        group=8
        dart run tool/live_build.dart
        ;;
    capture) group=8 ;;
    # Each restarts a unit of its own and measures how long an ask waits.
    deploy) group=1 ;;
    *)
        echo "usage: live.sh e2e|capture|deploy" >&2
        exit 64
        ;;
esac

files=("test/live/$FOLDER"/*_test.dart)
status=0
for ((at = 0; at < ${#files[@]}; at += group)); do
    dart test -P live --reporter=failures-only "${files[@]:at:group}" || status=1
done
exit "$status"
