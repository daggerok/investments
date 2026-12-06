#!/usr/bin/env bash
# Update the repos cloned in the investments folder (the parent of scripts/): ETFs hub, Stocks and the ETF brands.
# Fetch with prune and tags, switch to main (or master) whatever branch the repo is on (the current feature branch is left;
# commit or stash first, a dirty tree that conflicts makes the checkout fail), and pull it fast-forward only.
# A branch that origin rewrote with a data squash is followed by a reset when nothing local can be lost (follow_squashed).
# Output streams live with one job; with several jobs each repo's block is printed as soon as it finishes.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# the whole body is one brace group: bash parses it completely before running anything, so
# replacing this file mid-run (git pull) cannot make bash resume reading at a stale offset
{

usage() {
  cat <<USAGE
Usage: ./scripts/update.sh [options] [repo ...]

  (no arguments)            update every cloned repo
  repo ...                  update only these repos, separated by spaces and/or commas:
                              ./scripts/update.sh VanEck Tema
                              ./scripts/update.sh VanEck,Tema
                              ./scripts/update.sh VanEck,Tema SPDR      (names are case-insensitive)

Options:
  -p N, --parallel N, -j N, --jobs N
                            number of repos updated in parallel (default 3); -p 1 updates one
                            after another with live git output
                            Also -pN, -jN, --parallel=N, --jobs=N
  -l, --list                only print the repos that would be updated, touch nothing
  -h, --help                show this help

Clone missing repos first with ./scripts/install.sh
USAGE
}

die() { echo "update.sh: $*" >&2; exit 2; }
is_number() { case "$1" in ''|*[!0-9]*|0) return 1 ;; *) return 0 ;; esac; }

JOBS=3
LIST_ONLY=0
SELECTED=()
while [ $# -gt 0 ]; do
  case "$1" in
    -p|--parallel|-j|--jobs) [ $# -ge 2 ] || die "$1 expects a number"; JOBS="$2"; shift ;;
    --parallel=*|--jobs=*) JOBS="${1#*=}" ;;
    -p[0-9]*|-j[0-9]*) JOBS="${1#-?}" ;;
    -l|--list) LIST_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1 (see ./scripts/update.sh --help)" ;;
    *)
      IFS=',' read -r -a parts <<< "$1"
      for part in ${parts[@]+"${parts[@]}"}; do
        [ -n "$part" ] && SELECTED+=("$part")
      done
      ;;
  esac
  shift
done
is_number "$JOBS" || die "--parallel expects a positive number, got '$JOBS'"
command -v git >/dev/null 2>&1 || die "git is required"

# every cloned repo in the hub folder
CLONED=()
for dir in */; do
  dir="${dir%/}"
  [ -d "$dir/.git" ] && CLONED+=("$dir")
done
[ ${#CLONED[@]} -gt 0 ] || die "no cloned repos here: run ./scripts/install.sh first"

if [ ${#SELECTED[@]} -gt 0 ]; then
  LIST=()
  for want in "${SELECTED[@]}"; do
    lower="$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')"
    match=""
    for repo in "${CLONED[@]}"; do
      [ "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" = "$lower" ] && match="$repo" && break
    done
    [ -n "$match" ] || die "not cloned: $want (cloned: ${CLONED[*]}); run ./scripts/install.sh $want"
    case " ${LIST[*]-} " in *" $match "*) continue ;; esac # listed twice is updated once
    LIST+=("$match")
  done
else
  LIST=("${CLONED[@]}")
fi

if [ "$LIST_ONLY" = 1 ]; then
  printf '%s\n' "${LIST[@]}"
  echo "${#LIST[@]} repo(s) would be updated with $JOBS parallel job(s)."
  exit 0
fi

OUT="$(mktemp -d)"; trap 'rm -rf "$OUT"' EXIT
export OUT JOBS

# origin/<branch> was rewritten (the data squash of scripts/data-commit.ts pushes main with --force-with-lease, plan
# data-update-schedule 7.1), so the fast-forward pull failed. Follow it with a reset only when nothing local can be lost:
# the clone is on <branch>, its tree is clean, and every commit only it has was on origin before (HEAD is contained in an
# earlier tip of origin/<branch>, read from the remote-tracking reflog) or is a chore(data): commit. Else warn, leave it
follow_squashed() {
  local branch="$1" only old safe=""
  [ "$(git branch --show-current)" = "$branch" ] || { echo "Warning: not on $branch: left as it is"; return 1; }
  git fetch -q origin "$branch" || return 1
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "Warning: $branch diverged from origin/$branch and has uncommitted changes: left as it is"; return 1
  fi
  for old in $(git rev-list -g -n 50 "refs/remotes/origin/$branch" 2>/dev/null); do
    if git merge-base --is-ancestor HEAD "$old"; then safe="every local commit was on origin/$branch before"; break; fi
  done
  if [ -z "$safe" ]; then
    only="$(git log --format=%s "origin/$branch..$branch")"
    if [ -n "$only" ] && ! printf '%s\n' "$only" | grep -qv '^chore(data):'; then safe="only chore(data): commits differ"; fi
  fi
  if [ -z "$safe" ]; then
    echo "Warning: $branch has commits origin/$branch never had: left as it is (rebase them onto origin/$branch by hand)"; return 1
  fi
  echo "origin/$branch was rewritten by a data squash ($safe): following it with git reset --hard origin/$branch"
  git reset -q --hard "origin/$branch"
}

run_repo() {
  repo="$1"
  echo "========================================"
  echo "Processing repository: $repo"
  echo "========================================"
  (
    cd "$repo" || exit 1
    echo "Fetching with prune and tags..."
    git fetch -pat || exit 1
    target=""
    if git show-ref --verify --quiet refs/heads/main || git show-ref --verify --quiet refs/remotes/origin/main; then target="main"
    elif git show-ref --verify --quiet refs/heads/master || git show-ref --verify --quiet refs/remotes/origin/master; then target="master"; fi
    if [ -z "$target" ]; then echo "Warning: neither main nor master found, skipping."; exit 0; fi
    current="$(git branch --show-current)"
    [ "$current" = "$target" ] || echo "Currently on '${current:-detached HEAD}': switching to $target..."
    echo "Checking out $target..."
    git checkout "$target" || exit 1
    echo "Pulling $target (fast-forward only)..."
    git pull --ff-only origin "$target" || follow_squashed "$target" || exit 1
  )
  code=$?
  if [ $code -eq 0 ]; then echo "OK: $repo"; else echo "FAILED: $repo (exit $code)"; fi
  echo
  return $code
}

# one job: stream git output live; several jobs: print each repo's block as soon as it finishes
update_one() {
  repo="$1"
  if [ "$JOBS" -eq 1 ]; then
    run_repo "$repo" 2>&1 | tee "$OUT/$repo.log"
    code=${PIPESTATUS[0]}
  else
    run_repo "$repo" > "$OUT/$repo.log" 2>&1
    code=$?
    cat "$OUT/$repo.log"
  fi
  echo "$code" > "$OUT/$repo.code"
  return $code
}
export -f follow_squashed run_repo update_one

# 1h02m03s, 4m05s or 7s
dur() { local t=$1; if [ "$t" -ge 3600 ]; then printf '%dh%02dm%02ds' $((t / 3600)) $((t % 3600 / 60)) $((t % 60));
  elif [ "$t" -ge 60 ]; then printf '%dm%02ds' $((t / 60)) $((t % 60)); else printf '%ds' "$t"; fi; }
now() { date '+%Y-%m-%d %H:%M:%S'; }
RUN_START=$(now); RUN_SECONDS=$SECONDS
echo "Updating ${#LIST[@]} repo(s) with $JOBS parallel job(s) ..."
printf '%s\0' "${LIST[@]}" | xargs -0 -n1 -P "$JOBS" bash -c 'update_one "$1" || true' _
xargs_rc=${PIPESTATUS[1]}

failed=$(grep -L '^0$' "$OUT"/*.code 2>/dev/null | wc -l | tr -d ' ')
ok=$(grep -l '^0$' "$OUT"/*.code 2>/dev/null | wc -l | tr -d ' ')
echo "Done: $ok updated, $failed failed."
echo "Started $RUN_START, finished $(now), took $(dur $((SECONDS - RUN_SECONDS)))"
[ "$xargs_rc" -eq 0 ] || { echo "update.sh: xargs exited with $xargs_rc, some repos may not have been processed" >&2; failed=$((failed + 1)); }
[ $((ok + failed)) -ge ${#LIST[@]} ] || { echo "update.sh: ${#LIST[@]} repo(s) requested but $((ok + failed)) reported" >&2; failed=$((failed + 1)); }
if [ "$failed" -gt 0 ]; then
  echo "Failed:"; for f in "$OUT"/*.code; do grep -q '^0$' "$f" || { b="$(basename "$f" .code)"; grep -h '^FAILED: ' "$OUT/$b.log" | head -1; }; done
  exit 1
fi
}
exit $?
