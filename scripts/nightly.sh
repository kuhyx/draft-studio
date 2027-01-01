#!/usr/bin/env bash
# The full checks of the night run on kuhy's PC (the `nightly` bullet in
# CLAUDE.md). Every check runs even when one is red; red ones are named at the end.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# A headless Chrome still connects to X, and its first frame waited 92 s while
# X hung: no test may need the screen.
unset DISPLAY

red=()
run() {
    echo "=== $*"
    "$@" || red+=("$*")
}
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
in_dir() {
    local dir="$1"
    shift
    (cd "$dir" && queued "$@")
}
# The files that only a browser can run: they need dart:js_interop.
browser_files() { in_dir "$1" grep -rl "^import 'dart:js_interop" lib/src; }
# A file without a line to run (a table of constants) is no gap in the tests.
has_code() { grep -qE '=>|^[^=]*\{$|\)[^=]*\{$' "$1"; }

# Copies of server sources, which scripts/cover.sh holds to 100%. The server's
# phone_sources_test.dart fails when one differs or another file is beside them.
server_copy() { [[ "$1" == lib/src/phone/* ]]; }

# kuhy asked for 100% (2026-12-25). lcov lists only the files a test loaded,
# so each file in lib/ must be in it too. The VM cannot load a browser file,
# and Flutter counts no lines in Chrome: browser_tested runs those.
every_line_tested() {
    local file status=0 info="$1/coverage/lcov.info"
    in_dir "$1" flutter test --coverage --reporter=failures-only || return 1
    awk -F: '/^LF:/{f+=$2} /^LH:/{h+=$2} END{print "lines run: " h+0 " of " f+0; exit !(f && f==h)}' \
        "$info" || return 1
    while IFS= read -r file; do
        grep -qxF "SF:$file" "$info" || ! has_code "$1/$file" || server_copy "$file" ||
            grep -qxF "$file" <<<"$(browser_files "$1")" ||
            { echo "no test loads $1/$file"; status=1; }
    done < <(in_dir "$1" find lib/src -name '*.dart')
    return "$status"
}

# The tests marked `@TestOn('browser')`, in a hidden Chrome. Each browser file
# must be loaded by one of them, by itself or through another browser file.
browser_tested() {
    local file name tests status=0
    mapfile -t tests < <(in_dir "$1" grep -rl "^@TestOn('browser')" test)
    ((${#tests[@]})) || { echo "no browser test in $1"; return 1; }
    # By its full path: the one on PATH is a wrapper script that the test never
    # gets an answer from.
    # An update of the PC can leave Chromium without a library it needs: then
    # the next browser that starts runs them.
    if [[ -z "${CHROME_EXECUTABLE:-}" ]]; then
        for file in /usr/bin/chromium /opt/helium-browser-bin/helium; do
            timeout 30 "$file" --version >/dev/null 2>&1 && break
        done
        export CHROME_EXECUTABLE="$file"
    fi
    for file in "${tests[@]}"; do
        in_dir "$1" flutter test --platform chrome --reporter=failures-only "$file" || status=1
    done
    while IFS= read -r file; do
        name="/${file#lib/}';"
        (cd "$1" && browser_files . | xargs grep -lF "$name" "${tests[@]}" >/dev/null) ||
            { echo "no browser test loads $1/$file"; status=1; }
    done < <(browser_files "$1")
    return "$status"
}

run in_dir server dart analyze --fatal-infos
run scripts/cover.sh
for package in flutter app; do
    run in_dir "$package" flutter analyze
    run every_line_tested "$package"
done
run browser_tested app
run bash "$HOME/src/utils/scripts/check_dependency_freshness.sh" --all --strict

if ((${#red[@]})); then
    printf 'RED: %s\n' "${red[@]}"
    exit 1
fi
echo "all checks green"
