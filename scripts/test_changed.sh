#!/bin/bash

# ============================================================================
# Run only the tests related to files changed vs HEAD (staged, unstaged and
# untracked), in each of the three packages. Quiet: failures plus a one-line
# summary. A change without a test of its own name runs its whole package.
# ============================================================================

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
mapfile -t changed < <({ git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)

# The tests a changed file of package $1 needs; "all" when none has its name.
tests_for() {
    local package="$1" file="$2" test
    case "$file" in
        test/*_test.dart) [[ ! -e "$package/$file" ]] || echo "$file" ;;
        lib/src/*.dart)
            test="test/${file#lib/src/}"
            test="${test%.dart}_test.dart"
            if [[ -e "$package/$test" ]]; then echo "$test"; else echo all; fi
            ;;
        *.dart | pubspec.*) echo all ;;
    esac
}

status=0 ran=0
for package in server flutter app; do
    tool=flutter
    [[ "$package" != server ]] || tool=dart
    wanted=()
    for file in "${changed[@]}"; do
        [[ "$file" == "$package"/* ]] || continue
        mapfile -t -O "${#wanted[@]}" wanted < <(tests_for "$package" "${file#*/}")
    done
    ((${#wanted[@]})) || continue
    ran=1
    if [[ " ${wanted[*]} " == *" all "* ]]; then wanted=(); fi
    mapfile -t wanted < <(printf '%s\n' "${wanted[@]}" | sed '/^$/d' | sort -u)
    (cd "$package" && "$tool" test --reporter=failures-only "${wanted[@]}") || status=1
done
((ran)) || echo "no Dart changes vs HEAD: nothing to test"
exit "$status"
