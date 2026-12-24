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

run python -m pytest -q --cov
run in_web pnpm coverage
run bash "$HOME/src/utils/scripts/check_dependency_freshness.sh" --all --strict

if ((${#red[@]})); then
    printf 'RED: %s\n' "${red[@]}"
    exit 1
fi
echo "all checks green"
