#!/usr/bin/env bash
# Refresh the data of the repos cloned in the parent folder of scripts/ (the ETFs hub: the ETF brands; investments:
# Stocks and the ETF brands; a repo without data, like the hub itself, is not listed), up to 3 repos at a time,
# with each repo's own updater, then commit and push it the way its update-data.yml workflow does:
#   pull main fast-forward -> bun install --frozen-lockfile -> ./scripts/update-data.ts
#   -> git add api/<feed> -> commit "chore(data): update <Brand> ETF data" -> push (rebase and retry when main moved)
# The feed folder and the commit message are read from the repo's .github/workflows/update-data.yml. A workflow that commits
# with the shared block (`bun ./scripts/data-commit.ts api/<feed>`, plan data-update-schedule 7) is followed the same way:
# the block itself does the no-op check, the commit "chore(data): update data", the squash of 10+ data commits and the push.
# A main that was squashed on origin is followed when the tree is clean and only chore(data): commits were never on origin; local
# data commits are rebased when origin only moved on (follow_squashed); anything else is reported and left as it is.
# A repo that is not on main, has uncommitted changes outside its feed folder, or local commits that are not data commits (the
# push would publish them) is skipped and reported, never touched. So is a repo another run works in (.git/update-data.lock).
# Uncommitted changes inside the feed folder only are the leftover of an interrupted run (the updater writes, the
# commit never came): they are discarded before the pull, since the updater regenerates them anyway.
# A repo whose feed is not in git (Stocks: update-data.yml has no git add/commit and publishes with update-data.ts
# --publish) commits nothing: pull, install, restore the published feed when it is newer than api/<feed> or that is
# empty (./scripts/update-data.ts --restore-from --if-newer, like its workflow), run the updater (with --signals when
# its workflow does), remove the folders of delisted stocks (./scripts/update-data.ts --prune), then publish it with
# ./scripts/update-data.ts --publish (skipped with --no-push).
# Each repo prints when it started and finished and how long it took; the summary repeats it per repo and for the run.
# With no repo named, Stocks starts first (the longest run, owner 2026-11-27), then the ETF brands in name order; named repos run in the order given.
# -p N is the total number of repos running at the same time, Stocks included: -p 3 starts Stocks and 2 brands, and 3 brands once Stocks is done; -p 1 runs Stocks, then the brands one by one.
# -p N (--parallel N) updates up to N repos at the same time (owner 2026-11-19, -p 2026-11-24); every output line then starts with [<repo>].
# -l N (--limit N, for tests) passes MAX_FETCHES=N to every repo and commits, pushes and publishes nothing: the feed a repo
# wrote is discarded after its run (Stocks: its feed is not in git, it stays local and is not published). Every flag has an
# environment variable (UPDATE_DATA_LIMIT, UPDATE_DATA_PARALLEL, UPDATE_DATA_LIST=1, UPDATE_DATA_NO_PUSH=1); a flag beats it.
# Every run saves its output in logs/update-data/<date>_<time>/: <repo>.log per repo and summary.log (logs/ is
# gitignored, the last 30 runs are kept), so a failed repo can be read afterwards; the summary names each log.
# --tradingview (env UPDATE_DATA_TRADINGVIEW=1) is local only: instead of the updaters the workspace tool
# ../scripts/tradingview/update.ts writes TradingView patches into investments/.tradingview/ for the local app; no git, nothing
# published, refused in CI. TICKERS="SCHD SPY" limits it to these tickers, -l N to the first N funds per repo.
# --publish (only with --tradingview, env UPDATE_DATA_PUBLISH=1) then writes the tickers each round checked into api/<slug>/
# of their repos in ../investments (scripts/tradingview-overlay.ts) and publishes them, one repo after another: a brand with
# its own scripts/data-commit.ts (commit and push), Stocks with update-data.ts --publish. Tickers outside the round keep
# their files; api/<slug>/tradingview.json makes the data runs on GitHub leave the published ones alone for 60 minutes.
# The same file is ETFs/scripts/update-data.sh (ETFs hub) and scripts/update-data.sh (investments): change both together.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# An aggregator adds its own name as the first column of every line it prints (owner 2026-12-14: "if this is an aggregator
# then we will see aggregator data in just a script"): `investments  Stocks           191/7118  ABLV ...`, run from
# ETFs `ETFs         ...`. A repo's own script (Stocks, a brand) prints no such column. Width 11 = "investments", then one
# space, no brackets (owner 2026-12-15, etf-std OUTPUT.md "Line tags and columns").
HUB_NAME="$(basename "$PWD")"
# stop_run below stops every process of the run; the column filter ignores it and ends with its input, so the last lines get out
hub_column() { trap '' INT TERM HUP; awk -v c="$(printf '%-11s' "$HUB_NAME")" -v n="$HUB_NAME" '{ print ($0 == "" ? n : c " " $0); fflush() }'; }

# the whole body is one brace group: bash parses it completely before running anything, so
# replacing this file mid-run (git pull) cannot make bash resume reading at a stale offset
{
# `kill <pid>` reaches only this shell, and bash runs a trap only between two foreground commands: so the body below runs in the
# background with the terminal as its input, this shell waits for it and on TERM, Ctrl-C or a closed terminal stops every
# process of the run, so nothing is committed or pushed after it
descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do echo "$c"; descendants "$c"; done; }
(
trap : TERM
{

usage() {
  cat <<USAGE
Usage: ./scripts/update-data.sh [options] [repo ...]

  (no arguments)            update the data of every cloned repo, up to 3 at a time: Stocks starts first (the
                            longest run), then the ETF brands in name order
  repo ...                  only these repos, separated by spaces and/or commas (case-insensitive):
                              ./scripts/update-data.sh VanEck Tema
                              ./scripts/update-data.sh VanEck,Tema

Options (a flag beats its environment variable, which beats the default):
  --no-push                 commit the new data but do not push it (env UPDATE_DATA_NO_PUSH=1)
  --list                    only print the repos that would be updated, in the order they start (env UPDATE_DATA_LIST=1)
  -l N, --limit N           for tests: at most N funds or stocks per repo, nothing committed (env UPDATE_DATA_LIMIT)
                            MAX_FETCHES=N for every repo; nothing is committed, pushed or published and the data each
                            repo wrote is discarded after its run (Stocks: its feed is not in git, it stays local)
                            Also -lN, --limit=N
                              ./scripts/update-data.sh -l 3 Stocks,AAM
  --tradingview             local app only (env UPDATE_DATA_TRADINGVIEW=1): Stocks and ETF brand prices, NAV, AUM, dividends from
                            your TradingView session into investments/.tradingview/, shown by investments/scripts/serve.ts;
                            no updater, git or publish without --publish. TICKERS="SCHD SPY" limits it to these tickers
  --publish                 with --tradingview only (env UPDATE_DATA_PUBLISH=1): after each round write its tickers into the
                            data of their repos, commit and push them (Stocks: publish the site); other tickers stay as they
                            are and nothing is committed when nothing changed
                              TICKERS=SCHD ./scripts/update-data.sh Schwab --tradingview --publish
  -p N, --parallel N        update up to N repos at the same time (default 3), Stocks included (env UPDATE_DATA_PARALLEL)
                            -p 3 starts Stocks and 2 ETF brands; each output line then starts with [<repo>]; -p 1
                            updates one after another in plain sections (Stocks first), like a single repo does
                            Also -pN, --parallel=N
                            Keep N small (3-4): the repos share the SEC and Yahoo rate limits of your IP
                              ./scripts/update-data.sh -p 4
  --watch                   watch mode: run again after each run ends, until Ctrl-C (env UPDATE_DATA_WATCH=1)
  --interval=N              with --watch only: N minutes of pause after each run ends (env UPDATE_DATA_INTERVAL=N)
                            default 0: the next run starts at once, 30 s after a failed one
  -h, --help                show this help

Update controls are environment variables passed to every repo's ./scripts/update-data.ts, e.g.
  REQUEST_SLEEP=1 ./scripts/update-data.sh VanEck
(see "Update controls" in each repo's README). The output streams live; a summary is printed at the end and
the exit code is non-zero if any repo failed. Every run is also saved in logs/update-data/<date>_<time>/
(<repo>.log per repo and summary.log; logs/ is gitignored, the last 30 runs are kept).
USAGE
}

die() { echo "update-data.sh: $*" >&2; exit 2; }
# a wrong number: the same line as every update-data script prints (plan update-data-flags, Contract)
positive() { [[ "$2" =~ ^[1-9][0-9]*$ ]] || { echo "update-data: $1 needs a positive number, got '$2'" >&2; exit 2; }; }

# watch mode: run this same script again and again with the other arguments, one run after the other (never two at
# once), until Ctrl-C. --interval=N (env UPDATE_DATA_INTERVAL) is the pause after a run in minutes, default 0; with 0 a
# failed run is followed after 30 s. The same flags as gex `data:run` and the workspace update-data.sh
WATCH="${UPDATE_DATA_WATCH:-0}"
INTERVAL="${UPDATE_DATA_INTERVAL:-}"
CHILD=()
for arg in "$@"; do
  case "$arg" in
    --watch) WATCH=1 ;;
    --watch=*) die "--watch takes no value; the pause is --interval=N (minutes)" ;;
    --interval | --interval=*) INTERVAL="${arg#--interval}"; INTERVAL="${INTERVAL#=}"
      [ -n "$INTERVAL" ] || die "--interval=N needs a whole number of minutes, got ''" ;;
    *) CHILD+=("$arg") ;;
  esac
done
[[ "$WATCH" =~ ^[01]?$ ]] || die "UPDATE_DATA_WATCH takes 1; the pause is UPDATE_DATA_INTERVAL=N (minutes)"
if [ -n "$INTERVAL" ]; then
  [[ "$INTERVAL" =~ ^(0|[1-9][0-9]*)$ ]] || die "--interval=N needs a whole number of minutes, got '$INTERVAL'"
  [ "$WATCH" = 1 ] || die "--interval=N works with --watch only"
fi
if [ "$WATCH" = 1 ]; then
  INTERVAL="${INTERVAL:-0}"
  SELF="$PWD/scripts/update-data.sh"
  # a wrong --publish line stops here, not in every run of the loop
  case " ${CHILD[*]-} ${UPDATE_DATA_PUBLISH:-0} " in *' --publish '* | *' 1 ')
    checked="$(UPDATE_DATA_WATCH='' UPDATE_DATA_INTERVAL='' "$SELF" ${CHILD[@]+"${CHILD[@]}"} --list 2>&1)" || { code=$?; printf '%s\n' "$checked" | sed "s/^$HUB_NAME *//"; exit "$code"; } ;;
  esac
  # the pause sleeps in the background, where Ctrl-C is ignored: the trap stops it, or it would keep the output open
  SLEEP_PID=''
  trap '[ -z "$SLEEP_PID" ] || kill "$SLEEP_PID" 2>/dev/null; echo; echo "watch: stopped"; exit 0' INT TERM
  n=0
  while :; do
    n=$((n + 1))
    echo "watch: run $n starts at $(date '+%Y-%m-%d %H:%M:%S')"
    UPDATE_DATA_WATCH='' UPDATE_DATA_INTERVAL='' "$SELF" ${CHILD[@]+"${CHILD[@]}"}; code=$?
    if [ "$INTERVAL" -gt 0 ]; then
      next=$(( $(date +%s) + INTERVAL * 60 ))
      at="$(date -r "$next" '+%H:%M:%S' 2>/dev/null || date -d "@$next" '+%H:%M:%S' 2>/dev/null)"
      echo "watch: run $n ended with exit $code; next run in $INTERVAL min at $at (Ctrl-C stops)"
      sleep $((INTERVAL * 60)) & SLEEP_PID=$!; wait "$SLEEP_PID"; SLEEP_PID=''
    elif [ "$code" -eq 0 ]; then
      echo "watch: run $n ended with exit 0; next run starts now (Ctrl-C stops)"
    else
      # a pause, so a broken network or a rate limit does not spin a hot loop
      echo "watch: run $n ended with exit $code; next run in 30 s (Ctrl-C stops)"
      sleep 30 & SLEEP_PID=$!; wait "$SLEEP_PID"; SLEEP_PID=''
    fi
  done
fi

# every flag has an environment variable; a flag given below beats it
PUSH=1; [ "${UPDATE_DATA_NO_PUSH:-0}" != 1 ] || PUSH=0
LIST_ONLY=0; [ "${UPDATE_DATA_LIST:-0}" != 1 ] || LIST_ONLY=1
LIMIT="${UPDATE_DATA_LIMIT:-}"; LIMIT_FLAG=UPDATE_DATA_LIMIT
JOBS="${UPDATE_DATA_PARALLEL:-3}"; JOBS_FLAG=UPDATE_DATA_PARALLEL
TRADINGVIEW=0; [ "${UPDATE_DATA_TRADINGVIEW:-0}" != 1 ] || TRADINGVIEW=1
PUBLISH=0; [ "${UPDATE_DATA_PUBLISH:-0}" != 1 ] || PUBLISH=1
SELECTED=()
while [ $# -gt 0 ]; do
  case "$1" in
    --no-push) PUSH=0 ;;
    --list) LIST_ONLY=1 ;;
    --tradingview) TRADINGVIEW=1 ;;
    --publish) PUBLISH=1 ;;
    -l|--limit) LIMIT="${2:-}"; LIMIT_FLAG=-l; positive -l "$LIMIT"; shift ;;
    --limit=*) LIMIT="${1#*=}"; LIMIT_FLAG=-l; positive -l "$LIMIT" ;;
    -l?*) LIMIT="${1#-l}"; LIMIT_FLAG=-l; positive -l "$LIMIT" ;;
    -p|--parallel) JOBS="${2:-}"; JOBS_FLAG=-p; positive -p "$JOBS"; shift ;;
    --parallel=*) JOBS="${1#*=}"; JOBS_FLAG=-p; positive -p "$JOBS" ;;
    -p?*) JOBS="${1#-p}"; JOBS_FLAG=-p; positive -p "$JOBS" ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1 (see ./scripts/update-data.sh --help)" ;;
    *)
      IFS=',' read -r -a parts <<< "$1"
      for part in ${parts[@]+"${parts[@]}"}; do
        [ -n "$part" ] && SELECTED+=("$part")
      done
      ;;
  esac
  shift
done
# the values that came from the environment are checked here, named by their variable
[ -z "$LIMIT" ] || positive "$LIMIT_FLAG" "$LIMIT"
positive "$JOBS_FLAG" "$JOBS"
# --publish sends data to public repositories, so it never works by accident
if [ "$PUBLISH" = 1 ]; then
  [ "$TRADINGVIEW" = 1 ] || die "--publish works with --tradingview only (a run without it commits and pushes by itself)"
  [ -z "$LIMIT" ] || die "--publish does not go with -l: a limit run is a test and publishes nothing; name the tickers with TICKERS"
  [ "$PUSH" = 1 ] || die "--publish does not go with --no-push"
fi
# a limit run: every repo's updater fetches at most LIMIT funds or stocks (MAX_FETCHES of each repo's update-data.ts)
[ -z "$LIMIT" ] || export MAX_FETCHES="$LIMIT"
command -v git >/dev/null 2>&1 || die "git is required"
command -v bun >/dev/null 2>&1 || die "bun is required (./scripts/install.sh installs it)"

# every cloned repo with data in this folder: a git repo with its own updater and data workflow
CLONED=()
for dir in */; do
  dir="${dir%/}"
  [ -d "$dir/.git" ] && [ -f "$dir/scripts/update-data.ts" ] && [ -f "$dir/.github/workflows/update-data.yml" ] && CLONED+=("$dir")
done
[ ${#CLONED[@]} -gt 0 ] || die "no cloned data repos here: run ./scripts/install.sh first"
# Stocks is the longest single run (about 17 minutes): it starts first, the ETF brands follow in name order (owner 2026-11-27)
FIRST=()
REST=()
for repo in "${CLONED[@]}"; do
  if [ "$repo" = "Stocks" ]; then FIRST+=("$repo"); else REST+=("$repo"); fi
done
CLONED=(${FIRST[@]+"${FIRST[@]}"} ${REST[@]+"${REST[@]}"})

if [ ${#SELECTED[@]} -gt 0 ]; then
  LIST=()
  for want in "${SELECTED[@]}"; do
    lower="$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')"
    match=""
    for repo in "${CLONED[@]}"; do
      [ "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" = "$lower" ] && match="$repo" && break
    done
    [ -n "$match" ] || die "not cloned: $want (cloned: ${CLONED[*]}); run ./scripts/install.sh $want"
    case " ${LIST[*]-} " in *" $match "*) ;; *) LIST+=("$match") ;; esac
  done
else
  LIST=("${CLONED[@]}")
fi

# a data repo (pattern data-repo, it has scripts/item.ts) is computed from the feeds of the others: it runs after all of them, alone
EARLY=(); LATE=()
for repo in "${LIST[@]}"; do if [ -f "$repo/scripts/item.ts" ]; then LATE+=("$repo"); else EARLY+=("$repo"); fi; done
LIST=(${EARLY[@]+"${EARLY[@]}"} ${LATE[@]+"${LATE[@]}"}); PLAIN=("${LIST[@]}")

if [ "$LIST_ONLY" = 1 ]; then
  printf '%s\n' "${LIST[@]}"
  echo "${#LIST[@]} repo(s) would be updated, up to $JOBS at a time."
  if [ -n "$LIMIT" ]; then echo "limit: $LIMIT per repo (for tests, nothing committed), parallel: $JOBS"; else echo "limit: none, parallel: $JOBS"; fi
  exit 0
fi

# TradingView is local only: refused in CI before anything is written
if [ "$TRADINGVIEW" = 1 ]; then
  [ -z "${CI:-}${GITHUB_ACTIONS:-}" ] || { echo "update-data.sh: --tradingview is local only, it does not run in CI" >&2; exit 1; }
  [ -f ../scripts/tradingview/update.ts ] || die "--tradingview needs the workspace scripts/tradingview folder"
  [ "$PUBLISH" = 0 ] || [ -f ../investments/scripts/tradingview-overlay.ts ] || die "--publish needs the investments clone next to this folder"
fi

# the SEC contact (2026-12-09), never in a repo file: every updater takes SEC_UA from the environment, else the one line of
# ~/.config/daggerok/sec-ua. The first run in a terminal asks for it once and saves it there (mode 600); the value is never printed.
# Without both, Stocks stops and the ETF brands skip their SEC EDGAR fallback. ./scripts/sec-ua.sh copies the file into the
# repository secret SEC_UA of every repo (investments only)
SEC_UA_FILE="$HOME/.config/daggerok/sec-ua"
# TradingView asks nothing from the SEC
if [ "$TRADINGVIEW" = 0 ]; then
if [ -z "${SEC_UA:-}" ] && [ ! -s "$SEC_UA_FILE" ] && [ -t 0 ]; then
  # straight to the terminal: the column filter prints whole lines only, so the question would show up after the answer
  SEC_UA_ASK="SEC EDGAR asks automated tools for a contact (SEC_UA). Your name and email, saved once in $SEC_UA_FILE: "
  { printf '%s' "$SEC_UA_ASK" > /dev/tty; } 2>/dev/null || echo "$SEC_UA_ASK"
  SEC_UA_LINE=''
  IFS= read -r SEC_UA_LINE || true
  SEC_UA_LINE="$(printf '%s' "$SEC_UA_LINE" | tr -d '\r\000' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  if [ -n "$SEC_UA_LINE" ]; then
    mkdir -p "$(dirname "$SEC_UA_FILE")" && (umask 077 && printf '%s\n' "$SEC_UA_LINE" > "$SEC_UA_FILE") && chmod 600 "$SEC_UA_FILE" \
      && echo "saved in $SEC_UA_FILE (mode 600)"
    export SEC_UA="$SEC_UA_LINE"
  fi
  unset SEC_UA_LINE SEC_UA_ASK
fi
[ -n "${SEC_UA:-}" ] || [ -s "$SEC_UA_FILE" ] || echo "SEC_UA is not set and $SEC_UA_FILE is missing: Stocks will fail and the ETF brands skip their SEC EDGAR fallback; run this script once in a terminal (it asks) or write '<your name> <your email>' into that file"
fi

RESULTS=()
FAILED=0
OUT="$(mktemp -d)"; trap 'rm -rf "$OUT"' EXIT
# Ctrl+C (owner 2026-12-14: "our scripts cannot handle ctrl + c"): bash without job control starts background jobs with
# SIGINT ignored, so Ctrl+C ended only this script and its lanes, repos and loops ran on as orphans writing into the removed
# $OUT. On Ctrl+C or TERM stop the whole tree of this run (TERM is not ignored), then the EXIT trap cleans up
stop_tree() {
  trap '' INT TERM
  local pids; pids="$(descendants $$)"
  [ -z "$pids" ] || kill -TERM $pids 2>/dev/null
  echo; echo "stopped: Ctrl+C or TERM; every job of this run was stopped, a repo cut in the middle is cleaned up by the next run" >&2
  exit 130
}
trap stop_tree INT TERM
# the output of every run, readable after it: logs/update-data/<date>_<time>/<repo>.log and summary.log (gitignored)
LOGS="logs/update-data/$(date '+%Y-%m-%d_%H%M%S')"
mkdir -p "$LOGS" || die "cannot create $LOGS"
ls -1 logs/update-data | sort -r | tail -n +31 | while read -r old; do rm -rf "logs/update-data/$old"; done

# the reason a repo failed: printed in its section and shown again in the summary line
fail() { UPDATE_STATE="$1"; echo "$1"; }

# throw away what an updater wrote into <folder>: tracked files AND the index go back to HEAD (`git checkout -- <folder>` takes
# the files from the index, so the data an interrupted run had added stayed), new files are removed
discard_data() {
  if [ -n "$(git ls-tree HEAD -- "$1")" ]; then git restore --source=HEAD --staged --worktree -- "$1"
  else git rm -rqf --cached --ignore-unmatch -- "$1"; fi && git clean -qfd -- "$1"
}

# local commits on main that are not chore(data): ones, one line each: a push or a publish of the data would put them on origin
# without a pull request, the same rule as scripts/data-commit.ts. A run that sends nothing (--no-push, -l) does not ask
unfinished_work() {
  [ "$PUSH" -eq 1 ] && [ -z "$LIMIT" ] || return 0
  git log --format='%h %s' "origin/$1..$1" | grep -vE '^[0-9a-f]+ chore\(data\):'
}
skip_unfinished_work() { # returns 0 when the repo must be skipped
  local work; work="$(unfinished_work "$1")"
  [ -n "$work" ] || return 1
  fail "$(printf '%s\n' "$work" | grep -c .) local commit(s) on $1 are not data commits: skipped, the data push would publish them (move them to a branch first)"
  printf '%s\n' "$work" | head -n 5
}

# one data run per repo: a second one would take the half-written data of the first for leftovers and delete it. The lock is
# the symlink .git/update-data.lock (created at once with its content) to "<pid>|<start of that process>"; the lock of a run
# that was killed names a process that is gone, or a later one with the same pid, and is taken over
process_start() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | sed 's/[[:space:]]*$//'; }
run_locked() { # <repo folder> <command ...>
  local lock="$PWD/$1/.git/update-data.lock" me held attempt code; shift
  me="$$|$(process_start $$)"
  for attempt in 1 2 3; do
    if ln -sn "$me" "$lock" 2>/dev/null; then
      "$@"; code=$?
      [ "$(readlink "$lock")" != "$me" ] || rm -f "$lock"
      return $code
    fi
    held="$(readlink "$lock")" || continue # released just now
    if [ -n "${held#*|}" ] && [ "$(process_start "${held%%|*}")" = "${held#*|}" ]; then
      fail "another update-data run (pid ${held%%|*}) is working in this repo: skipped, run it again later"; return 1
    fi
    echo "the lock of a run that was killed (pid ${held%%|*}) is removed"
    mv -f "$lock" "$lock.$$" 2>/dev/null || continue
    # another run was faster and this is its fresh lock: give it back
    [ "$(readlink "$lock.$$")" = "$held" ] || ln -sn "$(readlink "$lock.$$")" "$lock" 2>/dev/null
    rm -f "$lock.$$"
  done
  fail "cannot take the lock $lock"; return 1
}

# the feed is not in git and the workflow publishes it with --publish (Stocks): update it locally and publish, commit nothing
publishes_itself() { grep -qE 'update-data\.ts --publish|actions/upload-pages-artifact' "$1/.github/workflows/update-data.yml"; }
update_local_only() {
  local repo="$1" workflow="$2" feed branch code
  feed="$(sed -nE 's/^[[:space:]]*path: (api\/[A-Za-z0-9._-]+)[[:space:]]*$/\1/p' "$workflow" | head -1)"
  [ -n "$feed" ] || { fail "cannot read the feed folder from $workflow"; return 1; }
  local signals=()
  grep -qE 'update-data\.ts[^#]*--signals' "$workflow" && signals=(--signals)
  cd "$repo" || { fail "cannot enter $repo"; return 1; }
  branch="$(git branch --show-current)"
  [ "$branch" = "main" ] || { fail "on '${branch:-detached HEAD}', not main: skipped (switch to main first)"; return 1; }
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    fail "uncommitted changes: skipped (commit or stash them first)"; git status --short --untracked-files=no; return 1
  fi
  echo "Pulling main (fast-forward only)..."
  git pull --ff-only origin main || follow_squashed main || { fail "git pull --ff-only failed (local main diverged from origin?)"; return 1; }
  ! skip_unfinished_work main || return 1
  echo "Installing packages..."
  bun install --frozen-lockfile || { fail "bun install --frozen-lockfile failed"; return 1; }
  # like the workflow: start from the published feed when it is newer than the local one (a workflow run on GitHub)
  # or the local one is empty; an up to date local feed is kept as it is
  echo "Restoring the published feed when it is newer (./scripts/update-data.ts --restore-from --if-newer) ..."
  bun ./scripts/update-data.ts --restore-from --if-newer || { fail "restoring the published $feed failed"; return 1; }
  echo "Running ./scripts/update-data.ts ${signals[*]-}..."
  bun ./scripts/update-data.ts ${signals[@]+"${signals[@]}"}
  code=$?
  [ $code -eq 0 ] || { fail "update-data.ts exited $code: $feed updated locally, not published"; return $code; }
  # a limit run: the feed is not in git, so nothing can be discarded; it stays local, never pruned or published
  if [ -n "$LIMIT" ]; then UPDATE_STATE="limit run: not published, local feed only"; return 0; fi
  # the folders of delisted stocks the index dropped (no price for 60 days): removed on every run, not by hand once a quarter
  if grep -q -- "'--prune'" scripts/update-data.ts; then
    echo "Removing delisted folders (./scripts/update-data.ts --prune) ..."
    bun ./scripts/update-data.ts --prune || echo "update-data.ts --prune failed: the delisted folders stay, publishing anyway"
  fi
  if [ "$PUSH" -eq 0 ]; then UPDATE_STATE="$feed updated locally, not published (--no-push)"; return 0; fi
  # main may have moved during the run: publish the newest code, --publish refuses code older than the site
  echo "Pulling main again before the publish..."
  git pull --ff-only origin main || { fail "$feed updated locally, not published: git pull --ff-only before the publish failed"; return 1; }
  ! skip_unfinished_work main || return 1 # committed while the updater ran
  bun install --frozen-lockfile || { fail "$feed updated locally, not published: bun install --frozen-lockfile failed"; return 1; }
  echo "Publishing (./scripts/update-data.ts --publish) ..."
  bun ./scripts/update-data.ts --publish || { fail "$feed updated locally, update-data.ts --publish failed"; return 1; }
  UPDATE_STATE="$feed updated and published, nothing committed"
}

# the fast-forward pull failed because <branch> and origin/<branch> both have commits the other lacks. Nothing local may be
# lost: the clone is on <branch>, its tree is clean, and every commit that was never on origin (known_tips) is a chore(data): one,
# the same rule as neverPushed of scripts/data-commit.ts. Then two cases:
#   origin was rewritten (the data squash of scripts/data-commit.ts pushes main with --force-with-lease, plan data-update-schedule
#   7.1): HEAD holds commits that origin had before and has no more -> reset to origin
#   origin only moved on: the local data commits (--no-push, a failed push) are rebased onto it; when origin changed the same
#   files its data wins, the commits are named and stay in git reflog, the updater downloads the data again
# The reset is --keep: it stops when an untracked file here is also in origin (FOLLOW_BLOCKED names it), --hard would overwrite it
FOLLOW_BLOCKED=""
# every tip origin/<branch> had in this clone; git clone writes no reflog entry, its tip is the "old" side of the first line
known_tips() {
  local ref="refs/remotes/origin/$1" log
  log="$(git rev-parse --git-path "logs/$ref")"
  { git reflog show -n 500 --format=%H "$ref" 2>/dev/null; [ ! -f "$log" ] || { head -c 40 "$log"; echo; }; } | grep -E '^[0-9a-f]{40}$' | grep -v '^0*$' | sort -u
}
follow_reset() {
  local branch="$1" dropped="$2" out files
  if out="$(git reset -q --keep "origin/$branch" 2>&1)"; then
    [ -z "$dropped" ] || printf '%s\n' "$dropped" | head -n 5 | sed 's/^/  dropped, still in git reflog: /'
    return 0
  fi
  files="$(LC_ALL=C comm -12 <(git ls-files --others --exclude-standard | LC_ALL=C sort) <(git ls-tree -r --name-only "origin/$branch" | LC_ALL=C sort))"
  if [ -n "$files" ]; then
    FOLLOW_BLOCKED="untracked working tree files:"$'\n'"$(printf '%s\n' "$files" | sed $'s/^/\t/')"
    echo "Warning: origin/$branch has file(s) that lie here untracked, nothing was changed: $(printf '%s\n' "$files" | head -n 3 | paste -sd, - | sed 's/,/, /g')"
  else
    FOLLOW_BLOCKED="$out"
    echo "Warning: cannot follow origin/$branch, nothing was changed: $(printf '%s\n' "$out" | head -n 1)"
  fi
  return 1
}
follow_squashed() {
  local branch="$1" only safe base both own
  FOLLOW_BLOCKED=""
  [ "$(git branch --show-current)" = "$branch" ] || { echo "Warning: not on $branch: left as it is"; return 1; }
  git fetch -q origin "$branch" || return 1
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "Warning: $branch diverged from origin/$branch and has uncommitted changes: left as it is"; return 1
  fi
  # shellcheck disable=SC2046  # a word list of commit ids
  only="$(git log --ignore-missing --format='%h %s' HEAD --not "origin/$branch" $(known_tips "$branch"))" || return 1
  if [ -n "$only" ] && printf '%s\n' "$only" | grep -qvE '^[0-9a-f]+ chore\(data\):'; then
    echo "Warning: $branch has commits origin/$branch never had: left as it is (rebase them onto origin/$branch by hand)"; return 1
  fi
  own=0; [ -z "$only" ] || own=$(printf '%s\n' "$only" | grep -c .)
  if [ "$own" -lt "$(git rev-list --count "origin/$branch..HEAD")" ]; then
    safe="every local commit was on origin/$branch before"; [ "$own" -eq 0 ] || safe="only chore(data): commits differ"
    echo "origin/$branch was rewritten by a data squash ($safe): following it with git reset --keep origin/$branch"
    follow_reset "$branch" "$only"; return
  fi
  base="$(git merge-base HEAD "origin/$branch")" || { echo "Warning: $branch and origin/$branch have no common commit: left as it is"; return 1; }
  both="$(LC_ALL=C comm -12 <(git diff --name-only --no-renames "$base" HEAD | LC_ALL=C sort) <(git diff --name-only --no-renames "$base" "origin/$branch" | LC_ALL=C sort) | grep -c .)"
  if [ "$both" -eq 0 ]; then
    echo "origin/$branch moved on: rebasing $own local data commit(s) onto it"
    git rebase -q "origin/$branch" && return 0
    git rebase --abort 2>/dev/null
    echo "Warning: the rebase onto origin/$branch failed: left as it is"; return 1
  fi
  echo "origin/$branch moved on and changed $both file(s) of $own local data commit(s) too: taking the data of origin with git reset --keep origin/$branch"
  follow_reset "$branch" "$only"
}

update_repo() {
  local repo="$1" workflow feed message branch attempt code shared out
  workflow="$repo/.github/workflows/update-data.yml"
  feed="$(sed -nE 's/^[[:space:]]*git add (api\/[A-Za-z0-9._-]+).*/\1/p' "$workflow" | head -1)"
  message="$(sed -nE 's/^[[:space:]]*git commit -m "([^"]+)".*/\1/p' "$workflow" | head -1)"
  # the shared data commit block: the feed is its first argument, the message is its own
  shared="$(sed -nE 's/^[[:space:]]*bun \.\/scripts\/data-commit\.ts (api(\/[A-Za-z0-9._-]+)?)([[:space:]].*)?$/\1/p' "$workflow" | head -1)"
  [ -z "$shared" ] || { feed="$shared"; message="chore(data): update data"; }
  if [ -z "$feed" ] && publishes_itself "$repo"; then
    update_local_only "$repo" "$workflow"; return $?
  fi
  [ -n "$feed" ] && [ -n "$message" ] || { fail "cannot read the feed folder or the commit message from $workflow"; return 1; }

  cd "$repo" || { fail "cannot enter $repo"; return 1; }
  branch="$(git branch --show-current)"
  [ "$branch" = "main" ] || { fail "on '${branch:-detached HEAD}', not main: skipped (switch to main first)"; return 1; }
  if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$feed")" ]; then
    fail "uncommitted changes outside $feed: skipped (commit or stash them first)"; git status --short --untracked-files=no -- . ":(exclude)$feed"; return 1
  fi
  if [ -n "$(git status --porcelain -- "$feed")" ]; then
    # only the data folder is dirty: an earlier run wrote it and was interrupted before the commit
    echo "leftover data of an interrupted run in $feed: discarded, the updater regenerates it"
    discard_data "$feed" || { fail "cannot discard the leftover data in $feed"; return 1; }
  fi

  echo "Pulling main (fast-forward only)..."
  git pull --ff-only origin main || follow_squashed main || { fail "git pull --ff-only failed (local main diverged from origin?)"; return 1; }
  ! skip_unfinished_work main || return 1
  echo "Installing packages..."
  bun install --frozen-lockfile || { fail "bun install --frozen-lockfile failed"; return 1; }

  echo "Running ./scripts/update-data.ts ..."
  bun ./scripts/update-data.ts
  code=$?
  # like the workflow: a run that failed for some funds still keeps every fund complete, so its data is committed
  if [ -n "$LIMIT" ]; then
    # a limit run commits nothing: what the updater wrote is thrown away, the tree is as clean as before
    discard_data "$feed" || { fail "limit run: cannot discard the data in $feed"; return 1; }
    UPDATE_STATE="limit run: data discarded$( [ $code -eq 0 ] || echo ", update-data.ts exited $code")"
    return $code
  fi
  [ $code -eq 0 ] || echo "update-data.ts exited with $code: committing what it wrote, like the workflow"

  if [ -n "$shared" ]; then
    # no-op check, commit, squash and push (or commit only with --no-push) by the repo's own scripts/data-commit.ts
    out="$(bun ./scripts/data-commit.ts "$feed" $( [ "$PUSH" -eq 1 ] || echo --no-push ) 2>&1)"
    local dc=$?
    printf '%s\n' "$out"
    [ $dc -eq 0 ] || { fail "scripts/data-commit.ts failed: the data stays uncommitted or local"; return 1; }
    if printf '%s\n' "$out" | grep -q '^no data change$'; then
      UPDATE_STATE="unchanged$( [ $code -eq 0 ] || echo ", update-data.ts exited $code")"
      return $code
    fi
    UPDATE_STATE="committed $(git rev-parse --short HEAD)$(printf '%s\n' "$out" | grep -q '^squash: [0-9]* data commits' && echo ' with a squash')"
    [ $code -eq 0 ] || UPDATE_STATE="$UPDATE_STATE (update-data.ts exited $code, some funds failed: see the section above)"
    if [ "$PUSH" -eq 1 ]; then UPDATE_STATE="$UPDATE_STATE, pushed"; else UPDATE_STATE="$UPDATE_STATE, not pushed (--no-push)"; fi
    return $code
  fi

  git add "$feed" || { fail "git add $feed failed"; return 1; }
  if git diff --cached --quiet -- "$feed"; then
    echo "$feed is already up to date"
    UPDATE_STATE="unchanged$( [ $code -eq 0 ] || echo ", update-data.ts exited $code")"
    return $code
  fi
  git commit -q -m "$message" -- "$feed" || { fail "git commit failed"; return 1; }
  UPDATE_STATE="committed $(git rev-parse --short HEAD)"
  [ $code -eq 0 ] || UPDATE_STATE="$UPDATE_STATE (update-data.ts exited $code, some funds failed: see the section above)"
  [ "$PUSH" -eq 1 ] || { UPDATE_STATE="$UPDATE_STATE, not pushed (--no-push)"; return $code; }
  # main may have moved while the updater ran (a CI data commit, a merge): rebase the data commit and retry
  ! skip_unfinished_work main || return 1 # committed while the updater ran
  for attempt in 1 2 3 4; do
    if git push -q origin main; then UPDATE_STATE="$UPDATE_STATE, pushed"; return $code; fi
    echo "push rejected: rebasing onto origin/main (attempt $attempt)"
    git pull --rebase -q origin main || { git rebase --abort 2>/dev/null; fail "rebase onto origin/main failed: the data commit stays local"; return 1; }
    UPDATE_STATE="committed $(git rev-parse --short HEAD)"
  done
  fail "push failed 4 times: the data commit stays local"
  return 1
}

# --tradingview --publish -------------------------------------------------------------------------------------------------

# the generatedAt of an index.json read from stdin
index_stamp() { sed -nE 's/^"generatedAt": "([^"]+)",?$/\1/p' | head -1; }

# the local api/stocks becomes the published one or stays equal to it: a local feed newer than the site holds data that was
# never published, and a publish from it would change tickers the round did not name. Run inside the Stocks clone
restore_published() {
  local site="" here=""
  bun ./scripts/update-data.ts --restore-from --if-newer || return 1
  if git fetch -q --depth 1 --no-tags origin gh-pages 2>/dev/null; then site="$(git show FETCH_HEAD:api/stocks/index.json 2>/dev/null | index_stamp)"; fi
  [ ! -f api/stocks/index.json ] || here="$(index_stamp < api/stocks/index.json)"
  if [ -n "$site" ] && [[ "$here" > "$site" ]]; then
    echo "the local api/stocks ($here) is newer than the site ($site): replaced by the published feed before the publish"
    bun ./scripts/update-data.ts --restore-from --yes || return 1
  fi
}

# a Stocks clone that may be published from: on main, clean, pulled, installed, with the published feed. Run inside it
ready_stocks() {
  local branch
  branch="$(git branch --show-current)"
  [ "$branch" = "main" ] || { fail "on '${branch:-detached HEAD}', not main: skipped (switch to main first)"; return 1; }
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    fail "uncommitted changes: skipped (commit or stash them first)"; git status --short --untracked-files=no; return 1
  fi
  git pull --ff-only origin main || follow_squashed main || { fail "git pull --ff-only failed (local main diverged from origin?)"; return 1; }
  ! skip_unfinished_work main || return 1
  bun install --frozen-lockfile || { fail "bun install --frozen-lockfile failed"; return 1; }
  restore_published || { fail "restoring the published api/stocks failed"; return 1; }
}
prepare_stocks() { cd Stocks && ready_stocks; }

# write the tickers of the round into the feed of <repo> and publish them; run inside investments
publish_repo() {
  local repo="$1" workflow feed shared branch files stamped text out log before sha="" overlay="$PWD/scripts/tradingview-overlay.ts"
  workflow="$repo/.github/workflows/update-data.yml"
  [ -f "$workflow" ] || { fail "no $workflow"; return 1; }
  shared="$(sed -nE 's/^[[:space:]]*bun \.\/scripts\/data-commit\.ts (api(\/[A-Za-z0-9._-]+)?)([[:space:]].*)?$/\1/p' "$workflow" | head -1)"
  feed="$shared"
  if [ -z "$shared" ]; then
    publishes_itself "$repo" || { fail "$workflow does not commit with scripts/data-commit.ts: not published"; return 1; }
    feed="$(sed -nE 's/^[[:space:]]*path: (api\/[A-Za-z0-9._-]+)[[:space:]]*$/\1/p' "$workflow" | head -1)"
    [ -n "$feed" ] || { fail "cannot read the feed folder from $workflow"; return 1; }
  fi
  cd "$repo" || { fail "cannot enter $repo"; return 1; }
  if [ -z "$shared" ]; then
    ready_stocks || return 1
  else
    branch="$(git branch --show-current)"
    [ "$branch" = "main" ] || { fail "on '${branch:-detached HEAD}', not main: skipped (switch to main first)"; return 1; }
    if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$feed")" ]; then
      fail "uncommitted changes outside $feed: skipped (commit or stash them first)"; git status --short --untracked-files=no -- . ":(exclude)$feed"; return 1
    fi
    if [ -n "$(git status --porcelain -- "$feed")" ]; then
      echo "leftover data of an interrupted run in $feed: discarded, the round writes it again"
      discard_data "$feed" || { fail "cannot discard the leftover data in $feed"; return 1; }
    fi
    git pull --ff-only origin main || follow_squashed main || { fail "git pull --ff-only failed (local main diverged from origin?)"; return 1; }
    ! skip_unfinished_work main || return 1
  fi
  out="$(bun "$overlay" apply "$repo" "$feed" --since "$SINCE")" || { fail "the round could not be written into $feed"; return 1; }
  read -r files stamped text <<< "$out"
  if [ -z "$shared" ]; then
    if [ "$files" = 0 ] && [ "$stamped" = 0 ]; then UPDATE_STATE="unchanged  $text; nothing published"; return 0; fi
    log="$(bun ./scripts/update-data.ts --publish 2>&1)" || { printf '%s\n' "$log"; fail "update-data.ts --publish failed"; return 1; }
    printf '%s\n' "$log"
    sha="$(printf '%s\n' "$log" | sed -nE 's/^.*gh-pages <- ([0-9a-f]+).*$/\1/p' | tail -1)"
    UPDATE_STATE="published  $text; commit ${sha:-on gh-pages}"
    return 0
  fi
  before="$(git rev-parse HEAD)"
  log="$(bun ./scripts/data-commit.ts "$feed" 2>&1)" || { printf '%s\n' "$log"; fail "scripts/data-commit.ts failed: the data stays local, the next round publishes it"; return 1; }
  printf '%s\n' "$log"
  [ "$(git rev-parse HEAD)" = "$before" ] || sha="$(git rev-parse --short HEAD)"
  # a data commit an earlier push left behind (only data commits can be there, see skip_unfinished_work)
  if [ "$(git rev-list --count origin/main..HEAD)" != 0 ]; then
    git push -q origin main || { fail "git push failed: the data commit stays local, the next round pushes it"; return 1; }
    sha="$(git rev-parse --short HEAD)"
  fi
  if [ -n "$sha" ]; then UPDATE_STATE="published  $text; commit $sha"; else UPDATE_STATE="unchanged  $text; nothing committed"; fi
}

# the line of <repo> in summary.log of the round gets what the publish did; the workspace script counts these lines
summary_line() { # <repo> <failed 0|1> <text>
  [ -f "$LOGS/summary.log" ] || return 0
  awk -v r="$1: " -v failed="$2" -v text="$3" 'index($0, r) == 9 { if (failed == 1) print "FAILED  " r text; else print $0 "; " text; next } { print }' \
    "$LOGS/summary.log" > "$OUT/summary.log" && cat "$OUT/summary.log" > "$LOGS/summary.log"
}

# one round of the workspace tool, then with --publish one repo after another
tradingview_run() {
  local repo code=0 round_code count state ok
  SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # the Stocks valuation is scaled from the published one, so the round reads the site's feed; publish_repo reports a failure
  if [ "$PUBLISH" = 1 ]; then
    case " ${LIST[*]} " in *' Stocks '*)
      ( cd ../investments && run_locked Stocks prepare_stocks ) > "$LOGS/Stocks.log" 2>&1 || echo "Stocks         the published feed was not restored, log: $LOGS/Stocks.log" ;;
    esac
  fi
  bun ../scripts/tradingview/update.ts --logs "$LOGS" "${LIST[@]}" || code=$?
  [ "$PUBLISH" = 1 ] || return $code
  for repo in "${LIST[@]}"; do
    [ ! -f "../investments/$repo/scripts/item.ts" ] || continue
    round_code=0; count="$(bun ../investments/scripts/tradingview-overlay.ts round "$repo" --since "$SINCE")" || round_code=$?
    [ "$round_code" != 0 ] || [ "$count" != 0 ] || continue
    ( cd ../investments && { UPDATE_STATE=""; run_locked "$repo" publish_repo "$repo"; echo "$?|$UPDATE_STATE" > "$OUT/$repo.publish"; } ) >> "$LOGS/$repo.log" 2>&1
    ok=1; state=""; IFS='|' read -r ok state < "$OUT/$repo.publish" 2>/dev/null || true
    if [ "$ok" = 0 ]; then
      printf '%-14s %s\n' "$repo" "$state"
      summary_line "$repo" 0 "$state"
    else
      printf '%-14s publish failed: %s, log: %s\n' "$repo" "${state:-see the log}" "$LOGS/$repo.log"
      summary_line "$repo" 1 "publish failed: ${state:-see the log}"
      code=1
    fi
  done
  return $code
}

# 1h02m03s, 4m05s or 7s
dur() { local t=$1; if [ "$t" -ge 3600 ]; then printf '%dh%02dm%02ds' $((t / 3600)) $((t % 3600 / 60)) $((t % 60));
  elif [ "$t" -ge 60 ]; then printf '%dm%02ds' $((t / 60)) $((t % 60)); else printf '%ds' "$t"; fi; }
# the repo column in front of every line of a repo (owner 2026-12-14): `<repo>` padded to the longest name of the repos that
# run next to each other (Stocks and the brands, Northern-Trust; a data repo runs alone after them), at least 14 = the
# OUTPUT_REPO_WIDTH the updaters use when they print the column themselves (etf-std output block, Stocks), then one space, no
# brackets (owner 2026-12-15): a line that already starts with the repo's own column is laid out already and only re-padded,
# never prefixed twice, so a repo run alone and the hub run show the same columns
NAME_W=14
for repo in "${CLONED[@]}"; do [ -f "$repo/scripts/item.ts" ] || [ ${#repo} -le $NAME_W ] || NAME_W=${#repo}; done
repo_column() {
  awk -v r="$1" -v w="$NAME_W" 'function fields(l,   t, body, n) {
      # every line has the same columns after the repo column (owner 2026-12-14), no brackets (owner 2026-12-15): progress n/N
      # (n right-aligned to 4, N left-aligned to 4) and one space, blank when the line has none, then TICKER (7) and status (10),
      # then the text. A line the repo did not lay out keeps its 13-wide tag (`[   25/51   ]`, `[ done      ]`): here the brackets
      # go, a word tag (`done`, `catalog`) is a status and moves into the status column, a line without a tag gets 27 spaces
      if (match(l, /^\[[^]]*\]/) && RLENGTH == 13) { t = substr(l, 2, 11); body = substr(l, 14); sub(/^ /, "", body); gsub(/^ +| +$/, "", t)
        if (t ~ /^[0-9]+\/[0-9]+$/) { split(t, n, "/"); return sprintf("%4s/%-4s ", n[1], n[2]) body }
        if (t == "") return sprintf("%10s", "") body
        return sprintf("%17s%-10s", "", t) body }
      return sprintf("%27s", "") l }
BEGIN { col = sprintf("%-" w "s ", r); own = sprintf("%-" (length(r) > 14 ? length(r) : 14) "s ", r) }
    { line = $0
      # a line that starts with the own column of the repo (the updater printed it, OUTPUT_REPO_WIDTH 14) is laid out already
      if (line == "" || line == r) print r; else if (index(line, own) == 1) print col substr(line, length(own) + 1); else print col fields(line)
      fflush() }'
}
now() { date '+%Y-%m-%d %H:%M:%S'; }
RUN_START=$(now); RUN_SECONDS=$SECONDS
# -p N is the total of a bigger run: the workspace scripts/update-data.sh keeps the number of slots its own repos (gex,
# fundamentals) use right now in the file UPDATE_DATA_RESERVED_FILE; the hub takes N minus that, and all N once they are done
slot_limit() {
  local r=0 l
  if [ -n "${UPDATE_DATA_RESERVED_FILE:-}" ] && [ -r "$UPDATE_DATA_RESERVED_FILE" ]; then r="$(cat "$UPDATE_DATA_RESERVED_FILE" 2>/dev/null)"; fi
  [[ "$r" =~ ^[0-9]+$ ]] || r=0
  l=$((JOBS - r)); [ "$l" -ge 1 ] || l=1
  echo "$l"
}
if [ "$TRADINGVIEW" = 1 ]; then tradingview_run; exit $?; fi
# one repo, or -p 1: the plain sections, one after another
if [ "$JOBS" -gt 1 ] && [ ${#EARLY[@]} -gt 1 ]; then # -p 1 falls through to the plain loop below: Stocks, then the brands one by one
  # parallel: each repo in its own background job with prefixed output; the results are read from $OUT afterwards
  echo "Updating the data of ${#LIST[@]} repo(s), up to $JOBS at a time, started $RUN_START ..."
  for repo in "${EARLY[@]}"; do
    while [ "$(jobs -rp | wc -l)" -ge "$(slot_limit)" ]; do wait -n 2>/dev/null || true; done
    (
      UPDATE_STATE=""
      started=$SECONDS; start_at=$(date '+%H:%M:%S')
      echo "Started $(now)"
      ( run_locked "$repo" update_repo "$repo"; echo "$?|$UPDATE_STATE" > "$OUT/$repo" )
      echo "$start_at|$(date '+%H:%M:%S')|$(dur $((SECONDS - started)))" > "$OUT/$repo.time"
      echo "Finished $(now), took $(dur $((SECONDS - started)))"
    ) 2>&1 | tee "$LOGS/$repo.log" | repo_column "$repo" &
  done
  wait
  for repo in "${EARLY[@]}"; do
    IFS='|' read -r code state < "$OUT/$repo" 2>/dev/null || { code=1; state=""; }
    IFS='|' read -r start_at end_at took < "$OUT/$repo.time" 2>/dev/null || { start_at="?"; end_at="?"; took="?"; }
    if [ "$code" -eq 0 ]; then RESULTS+=("OK      $repo: ${state:-done} ($start_at -> $end_at, $took)")
    else RESULTS+=("FAILED  $repo: ${state:-not committed} (exit $code, $start_at -> $end_at, $took), log: $LOGS/$repo.log"); FAILED=$((FAILED + 1)); fi
  done
  PLAIN=(${LATE[@]+"${LATE[@]}"}); PARALLEL_DONE=1
fi
[ "${PARALLEL_DONE:-0}" -eq 1 ] || echo "Updating the data of ${#LIST[@]} repo(s), one after another, started $RUN_START ..."
for repo in ${PLAIN[@]+"${PLAIN[@]}"}; do
  echo "========================================"
  echo "$repo"
  echo "========================================"
  started=$SECONDS; start_at=$(date '+%H:%M:%S')
  {
    UPDATE_STATE=""
    echo "Started $(now)"
    ( run_locked "$repo" update_repo "$repo"; echo "$?|$UPDATE_STATE" > "$OUT/$repo" )
    echo "Finished $(now), took $(dur $((SECONDS - started)))"
  } 2>&1 | tee "$LOGS/$repo.log" | repo_column "$repo"
  IFS='|' read -r code state < "$OUT/$repo" 2>/dev/null || { code=1; state=""; }
  took=$(dur $((SECONDS - started))); end_at=$(date '+%H:%M:%S')
  if [ "$code" -eq 0 ]; then RESULTS+=("OK      $repo: ${state:-done} ($start_at -> $end_at, $took)")
  else RESULTS+=("FAILED  $repo: ${state:-not committed} (exit $code, $start_at -> $end_at, $took), log: $LOGS/$repo.log"); FAILED=$((FAILED + 1)); fi
  echo
done

{
  echo "========================================"
  echo "Summary"
  echo "========================================"
  printf '%s\n' "${RESULTS[@]}"
  echo "Done: $((${#LIST[@]} - FAILED)) ok, $FAILED failed."
  echo "Started $RUN_START, finished $(now), took $(dur $((SECONDS - RUN_SECONDS)))"
  echo "Logs: $LOGS"
} | tee "$LOGS/summary.log"
[ "$FAILED" -eq 0 ] || exit 1
} 2>&1 | hub_column
exit $? # pipefail: the code of the body; PIPESTATUS is lost in bash 3.2 once the trap ran
) <&0 &
RUN_PID=$!
stop_run() {
  trap '' INT TERM HUP
  local pids; pids="$(descendants $$)"
  [ -z "$pids" ] || kill -TERM $pids 2>/dev/null
  wait "$RUN_PID"; exit $?
}
trap stop_run INT TERM HUP
wait "$RUN_PID"; exit $?
}
