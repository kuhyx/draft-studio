#!/bin/bash
# Deploy at any time: pull, build a release into a folder of its own, point release/live at it in
# one step, restart the unit at once, verify /version serves the new build. Nothing in flight is
# lost: Claude calls run in their own units and the new server replays the jobs it finds
# (server/lib/src/jobs.dart).
# Targets another instance through env (the restart test): DS_REPO (clone), DS_UNIT, DS_PORT,
# DS_RELEASES (folder holding live), DS_BUILD (build id), DS_SRC (a release built before: copied,
# not built), DS_NO_PULL=1 (no git).
set -euo pipefail
shopt -s inherit_errexit # stage runs in $(...): a build that fails or is still queued (75) must stop the deploy

readonly REPO="${DS_REPO:-$HOME/src/draft-studio}"
readonly REMOTE="https://github.com/kuhyx/draft-studio.git"
readonly UNIT="${DS_UNIT:-draft-studio.service}"
readonly PORT="${DS_PORT:-8794}"
readonly RELEASES="${DS_RELEASES:-$REPO/release}"
readonly KEEP=2 # newest releases kept; the live one is always kept too

pull() {
    if [[ ! -d "$REPO/.git" ]]; then
        git clone -q "$REMOTE" "$REPO"
    fi
    git -C "$REPO" pull -q --ff-only
}

build_id() {
    local build
    build="$(git -C "$REPO" rev-parse --short HEAD)"
    if [[ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]]; then
        build="${build}-dirty"
    fi
    echo "$build"
}

# Build into a folder of its own: the live server keeps its program and its page. Prints the name.
# Redeploying the build that is live must not remove the folder being served, so it gets a unique name.
stage() {
    local build="$1" name="build.$1" out
    [[ "$(readlink "$RELEASES/live" 2> /dev/null)" != "$name" ]] || name="$name.$(date +%s)"
    out="$RELEASES/$name"
    rm -rf "$out"
    mkdir -p "$RELEASES"
    if [[ -n "${DS_SRC:-}" ]]; then
        cp -a "$DS_SRC" "$out"
        printf '%s\n' "$build" > "$out/web/build-id"
    else
        DS_OUT="$out" DS_BUILD="$build" bash "$REPO/scripts/build.sh" >&2
    fi
    touch "$out" # newest release by mtime, whatever the copied tree carried
    echo "$name"
}

# release/live is never missing: a new link renamed over it is one step, and it moves the program
# and the page together.
swap() {
    ln -sfn "$1" "$RELEASES/live.next"
    mv -T "$RELEASES/live.next" "$RELEASES/live"
}

# Keep the KEEP newest releases (the live one is one of them, or kept on top); the rest goes.
prune() {
    local live name kept=0
    live="$(readlink "$RELEASES/live")"
    while IFS= read -r name; do
        if ((kept < KEEP)) || [[ "$name" == "$live" ]]; then
            kept=$((kept + 1))
        else
            rm -rf "${RELEASES:?}/$name"
        fi
    done < <(cd "$RELEASES" && ls -dt build.*)
}

install_unit() {
    [[ "$UNIT" == "draft-studio.service" ]] || return 0
    mkdir -p "$HOME/.config/systemd/user"
    sed "s#%h/src/draft-studio#$REPO#" "$REPO/systemd/$UNIT" > "$HOME/.config/systemd/user/$UNIT"
    systemctl --user daemon-reload
}

main() {
    local build name
    [[ "${DS_NO_PULL:-}" == 1 ]] || pull
    build="${DS_BUILD:-$(build_id)}"
    name="$(stage "$build")"
    swap "$name"
    prune
    install_unit
    systemctl --user restart "$UNIT"
    DS_WANT="$build" bash "$REPO/scripts/health.sh" "$PORT"
    echo "deployed $build: restarted now; jobs in flight resume by themselves"
}

main "$@"
