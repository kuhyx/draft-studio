#!/usr/bin/env bash
# The full checks of the night run on kuhy's PC (the `nightly` bullet in
# CLAUDE.md). Every check runs even when one is red; red ones are named at the end.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

red=()
run() {
    echo "=== $*"
    "$@" || red+=("$*")
}
in_dir() {
    local dir="$1"
    shift
    (cd "$dir" && "$@")
}
# kuhy asked for 100% (2026-12-25). lcov lists only the files a test loaded,
# so each file in lib/ must be in it too.
every_line_tested() {
    local file info="$1/coverage/lcov.info"
    in_dir "$1" flutter test --coverage --reporter=failures-only || return 1
    awk -F: '/^LF:/{f+=$2} /^LH:/{h+=$2} END{print "lines run: " h+0 " of " f+0; exit !(f && f==h)}' \
        "$info" || return 1
    while IFS= read -r file; do
        grep -qxF "SF:$file" "$info" || { echo "no test loads $1/$file"; return 1; }
    done < <(in_dir "$1" grep -rlE '=>|\{$' lib/src)
}

run in_dir server dart analyze --fatal-infos
run in_dir server dart run tool/cover.dart
for package in flutter app; do
    run in_dir "$package" flutter analyze
    run every_line_tested "$package"
done
run bash "$HOME/src/utils/scripts/check_dependency_freshness.sh" --all --strict

if ((${#red[@]})); then
    printf 'RED: %s\n' "${red[@]}"
    exit 1
fi
echo "all checks green"
