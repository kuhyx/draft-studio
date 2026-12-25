#!/usr/bin/env bash
# The full checks of the night run on kuhy's PC (the `nightly` bullet in
# CLAUDE.md). Every check runs even when one is red; red ones are named at the end.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# A fresh worktree has no venv, and the PC's python3 may lack pytest-cov.
python3 -m venv .venv
.venv/bin/pip install -q -e '.[dev]'
export PATH="$PWD/.venv/bin:$PATH"

red=()
run() {
    echo "=== $*"
    "$@" || red+=("$*")
}
in_web() {
    (cd web && "$@")
}
in_flutter() {
    (cd flutter && "$@")
}
# kuhy asked for 100% here (2026-12-25). lcov lists only the files a test
# loaded, so each file in lib/ must be in it too.
every_line_tested() {
    local file
    (cd flutter && flutter test --coverage --reporter=failures-only test/*_test.dart) || return 1
    awk -F: '/^LF:/{f+=$2} /^LH:/{h+=$2} END{print "lines run: " h+0 " of " f+0; exit !(f && f==h)}' \
        flutter/coverage/lcov.info || return 1
    while IFS= read -r file; do
        grep -qxF "SF:$file" flutter/coverage/lcov.info || { echo "no test loads $file"; return 1; }
    done < <(cd flutter && grep -rlE '=>|\{$' lib/src)
}

run python -m pytest -q --cov
run in_web pnpm coverage
run in_flutter flutter analyze
run every_line_tested
run bash "$HOME/src/utils/scripts/check_dependency_freshness.sh" --all --strict

if ((${#red[@]})); then
    printf 'RED: %s\n' "${red[@]}"
    exit 1
fi
echo "all checks green"
