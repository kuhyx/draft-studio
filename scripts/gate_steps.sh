#!/bin/bash

# ============================================================================
# Prints the tests of CLAUDE.md's `test` bullet as commands, one per line, each
# under 60 s. The night runner gives each a step of its own: all three packages
# in one call were cut off at 60 s (2026-12-31).
# ============================================================================

set -euo pipefail

readonly PARTS=3
for ((part = 0; part < PARTS; part++)); do
    echo "cd server && dart test --reporter=failures-only --total-shards=$PARTS --shard-index=$part --shard-by-suite"
done
echo "cd flutter && flutter test --reporter=failures-only"
echo "cd app && flutter test --reporter=failures-only"
