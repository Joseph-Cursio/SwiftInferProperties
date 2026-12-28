#!/bin/bash
# Local CI: what .github/workflows/ci.yml ran on GitHub until 2026-12-27, on this machine.
#
#   make ci          both halves (macOS, then Linux in Docker)
#   make ci-macos    lint, measurement self-tests and the fast suite
#   make ci-linux    the fast suite in the official Swift image
#
# Environment:
#   LOCAL_CI_CLEAN=1         start from empty checkouts, downloading every dependency again
#   LOCAL_CI_OFFLINE=1       fetch nothing; use the revisions and dependencies last fetched
#   LOCAL_CI_DIR=path        where checkouts, logs and history live (~/Library/Caches/swift-infer-ci)
#   LOCAL_CI_IMAGE=image     the Linux image (swift:6.4-noble)
#   LOCAL_CI_TIMEOUT=60m     limit for each half
#
# WHY NOT JUST `make test-fast` IN THE WORKING TREE. GitHub tested something a working tree is
# not, and each difference has a failure behind it that only shows on another machine:
#   - a clean checkout of the COMMIT, so a file nobody added to git breaks the build;
#   - merged with the current main, so two changes that are only wrong together are caught;
#   - dependencies resolved afresh: Package.resolved is gitignored, so a working tree keeps the
#     versions it resolved months ago while a new clone gets today's;
#   - siblings at their own main, not at whatever `../<name>` has checked out.
# So this keeps its own checkouts and never touches the working tree or the siblings beside it.
# Every run compiles from nothing (`swift package clean`; only downloads are kept): an incremental
# build finds modules left by an earlier commit, so an import of a deleted target still compiles.
#
# UNCOMMITTED CHANGES ARE NOT TESTED. The script says so when there are any.
#
# WHAT GITHUB CHECKED AND THIS DOES NOT:
#   - Xcode's compiler. The macOS half uses the Makefile's swift.org toolchain. To check Xcode's:
#     make ci-macos SWIFT=/usr/bin/swift
#   - Linux on x86_64. Docker on an Apple silicon Mac runs the arm64 image.
#   - main after each merge. If main moved since the last verdict, run this again before merging.
#   - The newest 6.4 image. Docker keeps the one it has; `docker pull swift:6.4-noble` updates it.

set -uo pipefail

SUBJECT=SwiftInferProperties
# Some fast tests read these at `../<name>`: DeferralFalsifierTests fails without the first two,
# and SEICrossRepoPinTests and EffectVocabularyCrossRepoTests skip without SwiftProjectLint and
# SwiftIdempotency. .swiftlint.yml takes its rules from SwiftLintConfig.
SIBLINGS="SwiftPropertyLaws SwiftProjectLint SwiftIdempotency SwiftLintConfig"

die() { echo "local-ci: $*" >&2; exit 1; }

# Bring the checkout at $1 to revision $2, dropping everything git does not track except what
# holds the downloaded dependencies: .build (compiled products are dropped by `resolve_and_clean`)
# and Package.resolved, which an online run rewrites. A killed run can leave git's lock files.
checkout_clean() {
    rm -f "$1/.git/index.lock" "$1/.git/HEAD.lock"
    git -C "$1" -c advice.detachedHead=false checkout --quiet --force --detach "$2" &&
        git -C "$1" clean -ffdxq -e /.build -e /Package.resolved
}

# With the swift at $1: today's dependency versions, and no compiled products.
resolve_and_clean() {
    if [ "${LOCAL_CI_OFFLINE:-}" != 1 ]; then
        "$1" package update || return 1
    fi
    "$1" package clean
}

# `swift test` exits 0 when its filter leaves no scenarios to run, so look for them in the log.
require_scenarios() {
    grep -qE 'Test scenario\(_:\) with [1-9][0-9]* test cases? passed' "$1" && return 0
    echo "error: no InferSpecs scenarios passed. Check the target still runs in the fast suite."
    return 1
}

# ---------------------------------------------------------------------------------------------
# Inside the container. /src is the host's prepared checkouts (read-only), /work a volume that
# keeps the container's own checkouts and build directories.
# ---------------------------------------------------------------------------------------------
linux_main() {
    if [ "$(id -u)" -eq 0 ]; then
        # As an ordinary user: two tests make a file unreadable with mode 000, which root can
        # read anyway. GitHub's container job ran as root and had to skip them.
        useradd --uid 4242 --create-home ci && mkdir -p /work/home && chown ci /work /work/home || exit 1
        exec runuser -u ci -- env HOME=/work/home "$0" --in-container
    fi
    swift --version || exit 1
    git config --global --replace-all safe.directory '*' || exit 1
    local repo
    for repo in $SUBJECT $SIBLINGS; do
        git init --quiet "/work/$repo" || exit 1
        git -C "/work/$repo" fetch --quiet --no-tags "/src/$repo" HEAD &&
            checkout_clean "/work/$repo" FETCH_HEAD || exit 1
    done
    cd "/work/$SUBJECT" || exit 1

    # One compiler job per GB: unrestricted, SwiftPM starts one per core, and a Docker VM has
    # many cores and little memory.
    local cores jobs
    cores=$(nproc)
    jobs=$(awk '/^MemAvailable/ { print int($2 / 1048576) }' /proc/meminfo)
    [ "$jobs" -ge 2 ] || jobs=2
    [ "$jobs" -le "$cores" ] || jobs=$cores
    echo "building with $jobs jobs on $cores cores"

    # The second --skip drops three tests that need the measurement corpora, clones of other
    # projects that exist only on a developer machine. They fail by design where there are none.
    # They run in the macOS half.
    resolve_and_clean swift &&
        swift build --build-tests --jobs "$jobs" --disable-experimental-prebuilts &&
        swift test --jobs "$jobs" --disable-experimental-prebuilts \
            --skip "$FAST_SKIP_RE" \
            --skip 'theManifestResolves|tildePathsResolve|revisionsDoNotPostdateTheirMeasurement' \
            2>&1 | tee /tmp/test.log &&
        require_scenarios /tmp/test.log
}

if [ "${1:-}" = --in-container ]; then
    linux_main
    exit
fi

# ---------------------------------------------------------------------------------------------
# On the host. In braces so that bash reads all of it before running any: it reads a script as it
# goes, and one edited in place during a run went on from the wrong line and exited 0 on a failure.
# ---------------------------------------------------------------------------------------------
{
RUN_MACOS=1
RUN_LINUX=1
case "${1:-all}" in
    all) ;;
    macos) RUN_LINUX=0 ;;
    linux) RUN_MACOS=0 ;;
    *) die "usage: $0 [all|macos|linux]" ;;
esac

# Git sets GIT_DIR and others for hooks and `rebase --exec`, and they outrank `git -C`: every
# command below would act on the caller's repository. From a linked worktree that moved its HEAD.
unset $(git rev-parse --local-env-vars)

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
REPO="$(git -C "$(dirname "$SELF")" rev-parse --show-toplevel)" || die "not in a git checkout"
CI_DIR="${LOCAL_CI_DIR:-$HOME/Library/Caches/swift-infer-ci}"
IMAGE="${LOCAL_CI_IMAGE:-swift:6.4-noble}"
LIMIT="${LOCAL_CI_TIMEOUT:-60m}"
CONTAINER=swift-infer-local-ci
VOLUME=swift-infer-local-ci
mkdir -p "$CI_DIR/work" "$CI_DIR/logs" && CI_DIR="$(cd "$CI_DIR" && pwd -P)" || die "cannot create $CI_DIR"
WORK="$CI_DIR/work"
LOGS="$CI_DIR/logs"
# If a checkout's .git is damaged, git must fail rather than use a repository around CI_DIR.
export GIT_CEILING_DIRECTORIES="$WORK"
# Read before waiting for the lock: the caller means the commit that is current now.
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)" || die "cannot read HEAD of $REPO"

# One run at a time: every run shares the container and the volume, and two at once would only slow
# each other down. The lock is on a descriptor that everything started
# here inherits, so it lasts until the last process of the run is gone, however the run ended.
LOCK="$HOME/Library/Caches/swift-infer-ci.lock"

# Kill the test processes of a run, which `swift test` puts in a process group of their own, where
# `timeout` does not reach them. They hold the lock's descriptor and have the checkout's build
# directory in their command; other people's processes don't have both. With `orphans`, only those
# whose run is dead, which would otherwise hold the lock for ever.
kill_test_processes() {
    local pid
    for pid in $(lsof -t "$LOCK" 2>/dev/null); do
        ps -o ppid=,command= -p "$pid" |
            grep -F "/work/$SUBJECT/.build/" | grep -qE "^ *${1:+1 }" && kill -KILL "$pid"
    done
}

exec 9>"$LOCK" || die "cannot open the lock file"
if ! lockf -s -t 0 9; then
    echo "local-ci: waiting for another run to finish"
    until lockf -s -t 10 9; do kill_test_processes orphans; done
fi

if [ "$RUN_LINUX" = 1 ]; then
    docker info >/dev/null 2>&1 || die "Docker is not running, so the Linux half cannot run.
  Start Docker Desktop, or run only the macOS half with: make ci-macos"
    docker rm -f "$CONTAINER" >/dev/null 2>&1   # left by a run that was killed
fi

if [ "${LOCAL_CI_CLEAN:-}" = 1 ]; then
    [ "${LOCAL_CI_OFFLINE:-}" != 1 ] || die "LOCAL_CI_CLEAN needs the network; unset LOCAL_CI_OFFLINE"
    for repo in $SUBJECT $SIBLINGS; do
        rm -rf "${WORK:?}/$repo" || die "cannot remove $WORK/$repo"
    done
    if [ "$RUN_LINUX" = 1 ] && docker volume inspect "$VOLUME" >/dev/null 2>&1; then
        docker volume rm "$VOLUME" >/dev/null || die "cannot remove the volume $VOLUME"
    fi
fi

# Fetch $2's main into the checkout for $1, as refs/remotes/origin/main.
fetch_main() {
    git init --quiet "$WORK/$1" || die "cannot create $WORK/$1"
    if [ "${LOCAL_CI_OFFLINE:-}" != 1 ]; then
        git -C "$WORK/$1" fetch --quiet --no-tags "$2" +main:refs/remotes/origin/main ||
            die "cannot fetch main from $2. LOCAL_CI_OFFLINE=1 uses the last one fetched."
    fi
    git -C "$WORK/$1" rev-parse --quiet --verify origin/main >/dev/null ||
        die "no main fetched for $1 yet, so LOCAL_CI_OFFLINE=1 cannot work"
}

ORIGIN="$(git -C "$REPO" remote get-url origin)" || die "$REPO has no origin"
for repo in $SIBLINGS; do
    fetch_main "$repo" "${ORIGIN/$SUBJECT/$repo}"
    checkout_clean "$WORK/$repo" origin/main || die "cannot check out $repo"
done
fetch_main "$SUBJECT" "$ORIGIN"

TREE="$WORK/$SUBJECT"
git -C "$TREE" fetch --quiet --no-tags "$REPO" "$HEAD_SHA" || die "cannot fetch $HEAD_SHA from $REPO"
checkout_clean "$TREE" "$HEAD_SHA" || die "cannot check out $HEAD_SHA"
git -C "$TREE" -c user.name=local-ci -c user.email=local-ci@localhost -c commit.gpgsign=false \
    merge --quiet --no-edit origin/main ||
    die "$HEAD_SHA does not merge cleanly with main"

WHAT="$(git -C "$REPO" log -1 --format='%h %s' "$HEAD_SHA")"
MAIN="$(git -C "$TREE" rev-parse --short origin/main)"
echo "local-ci: testing $WHAT"
echo "          merged with main at $MAIN"
if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
    DIRTY=" (uncommitted changes were NOT tested)"
    echo "          NOT testing the uncommitted changes in $REPO"
else
    DIRTY=""
fi

kill_leftovers() {
    kill_test_processes
    [ "$RUN_LINUX" = 0 ] || docker rm -f "$CONTAINER" >/dev/null 2>&1
}

STAGE_PID=
stop_everything() {
    trap '' INT TERM HUP
    if [ -n "$STAGE_PID" ]; then
        kill "$STAGE_PID" 2>/dev/null
        wait "$STAGE_PID" 2>/dev/null
    fi
    kill_leftovers
    echo "local-ci: interrupted" >&2
    exit 130
}
trap stop_everything INT TERM HUP

# Run a half with its output in a log, and print the log's useful end if it fails.
stage() {
    local name="$1" log="$LOGS/$1.log" began status
    shift
    began=$(date +%s)
    echo "local-ci: $name running, log at $log"
    # In the background because `timeout` leaves the terminal's process group: a foreground one
    # would not see Ctrl-C, and bash would not run the trap until it had finished.
    timeout -k 30 "$LIMIT" "$@" >"$log" 2>&1 &
    STAGE_PID=$!
    wait "$STAGE_PID"
    status=$?
    STAGE_PID=
    kill_leftovers
    SWIFT_VERSION="$(grep -oE 'Swift version [0-9.]+ \([^ )]+' "$log" | head -1 | cut -d' ' -f3-)"
    if [ $status -eq 0 ]; then
        # Swift Testing prints one total per test target.
        RESULT="$(grep -oE 'Test run with [0-9]+ tests' "$log" |
            awk -v seconds=$(($(date +%s) - began)) '{ tests += $4 }
                END { printf "passed %d tests in %d targets in %ds", tests, NR, seconds }')"
    else
        RESULT="FAILED"
        [ $status -ne 124 ] || RESULT="FAILED (stopped after $LIMIT)"
        echo "---- $name: errors"
        grep -E 'error:|recorded an issue|✘' "$log" | head -20
        echo "---- $name: end of log"
        tail -15 "$log"
        echo "----"
        FAILED=1
    fi
    [ -z "$SWIFT_VERSION" ] || RESULT="$RESULT on Swift $SWIFT_VERSION)"
    echo "local-ci: $name $RESULT"
}

macos_half() {
    # `test-fast` fails when it takes longer than a budget, which catches a slow test on a quiet
    # machine. Here it would fail a good commit because other work is running, so it is raised to
    # the default time limit.
    local swift
    swift="$(make -s -C "$TREE" print-SWIFT)" || return 1
    "$swift" --version && cd "$TREE" &&
        resolve_and_clean "$swift" &&
        "$swift" build --build-tests &&
        make --no-print-directory test-fast FAST_BUDGET_SECONDS=3600 &&
        require_scenarios "$LOGS/macos.log"
}

cp "$SELF" "$CI_DIR/local_ci.sh" || die "cannot copy the script to $CI_DIR"
FAILED=0
MACOS=skipped
LINUX=skipped
if [ "$RUN_MACOS" = 1 ]; then
    export -f macos_half resolve_and_clean require_scenarios
    export TREE LOGS
    stage macos bash -c macos_half
    MACOS=$RESULT
fi
if [ "$RUN_LINUX" = 1 ]; then
    FAST_SKIP_RE="$(make -s -C "$TREE" print-FAST_SKIP_RE)" || die "cannot read FAST_SKIP_RE"
    # A copy, because the caller may switch branches during the macOS half.
    stage linux docker run --rm --init --name "$CONTAINER" \
        --env LOCAL_CI_OFFLINE="${LOCAL_CI_OFFLINE:-}" \
        --env FAST_SKIP_RE="$FAST_SKIP_RE" \
        --volume "$WORK:/src:ro" --volume "$VOLUME:/work" \
        --volume "$CI_DIR/local_ci.sh:/local_ci.sh:ro" \
        "$IMAGE" /local_ci.sh --in-container
    LINUX=$RESULT
fi

printf '%s\t%s\t%s\tmacos: %s\tlinux: %s\n' \
    "$(date '+%Y-%m-%d %H:%M')" "$HEAD_SHA" "$MAIN" "$MACOS" "$LINUX" >>"$CI_DIR/history.tsv"
echo
echo "local-ci: $WHAT$DIRTY"
echo "          macOS $MACOS; Linux $LINUX"
exit $FAILED
}
