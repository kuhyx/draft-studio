#!/bin/bash

# ============================================================================
# Every server test with coverage, and the lines they miss. In parts, each a
# call (and a build slot) of its own: counting lines compiles all of lib again
# for each test file, 300 s of CPU for the whole suite. Exits 1 when a test
# fails or a line is missed. A few tests alone: server/tool/cover.dart.
#
# --no-dds: with that debugging service on, the VM sends each test file's
# connection on to it with a redirect and closes at once. The client then
# sometimes saw only the close, and a test file failed to load (1 run in 8).
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../server"
readonly PARTS=3
hits="$(mktemp -d /var/tmp/draft-studio-cover.XXXXXX)"
readonly hits
trap 'rm -rf "$hits"' EXIT

# Exit 75 is no result: the PC's build queue was busy and the command has not
# run. Ask again until it has.
queued() {
    local rc
    while :; do
        rc=0
        "$@" || rc=$?
        ((rc == 75)) || return "$rc"
    done
}

status=0
for ((part = 0; part < PARTS; part++)); do
    queued dart run --no-dds test --coverage="$hits/$part" --reporter=failures-only \
        --total-shards="$PARTS" --shard-index="$part" --shard-by-suite || status=1
done
queued dart run tool/cover.dart --hits "$hits" || status=1
exit "$status"
