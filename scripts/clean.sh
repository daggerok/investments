#!/usr/bin/env bash
# Remove the repos cloned in the investments folder (the parent of scripts/): ETFs hub, Stocks and the ETF brands.
# A repo with uncommitted changes, unpushed commits, a detached-HEAD commit, a linked worktree or stash entries is NEVER removed, and
# neither is a repo on which git itself errors: it is kept with its path, the reason and the git command that shows it.
# Build, test and tooling junk (.idea, node_modules, dist, .parcel-cache, .venv, target, .temp, .selfcheck, ...) does not count;
# local data and secrets (.env, google.json, api data that is not committed) do count, so such a repo is kept.
# A repo that holds other repos (the ETFs hub) first runs its own scripts/clean.sh, then every nested repo that is
# still there is checked with the same rules at any depth; the parent is removed only when all of them are clean.
# Only the known repos are touched; the investments files themselves are never removed.
# The same rules and code as the workspace scripts/clean.sh. Keep REPOS equal to the list in install.sh.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# the whole body is one brace group: bash parses it completely before running anything, so
# replacing this file mid-run (git pull) cannot make bash resume reading at a stale offset
{

REPOS=(ETFs Stocks AAM aberdeen Amplify ARK Capital-Group Fidelity First-Trust Franklin Global-X Goldman-Sachs Invesco iShares JPMorgan Neos Northern-Trust Pacer Parametric ProShares Schwab SP-Funds SPDR Sprott Tema Themes VanEck Vanguard VictoryShares WisdomTree Xtrackers)
# the data repos investments reads (package.json "dataDeps".reads, pattern data-repo) are clones here too: known names
# that REPOS never lists. Without bun or the installed resolver only REPOS is known (the workspace clean.sh still
# checks such a clone as a nested repo before it removes investments)
KNOWN=("${REPOS[@]}")
DATA_DEPS="${DATA_DEPS:-node_modules/scores-core/data-deps.ts}"
if command -v bun >/dev/null 2>&1 && [ -f "$DATA_DEPS" ]; then
  for name in $(bun "$DATA_DEPS" reads . 2>/dev/null); do KNOWN+=("$name"); done
fi
# untracked or ignored paths with one of these components are junk and never a reason to keep a repo
JUNK='(^|/)(\.idea|\.DS_Store|node_modules|dist|\.parcel-cache|\.cache|\.venv|__pycache__|target|project/project|\.bloop|\.bsp|\.metals|\.expo|\.pytest_cache|\.ruff_cache|\.mypy_cache|\.temp[^/]*|\.selfcheck|\.uitest|\.check|\.work)(/|$)'

usage() {
  cat <<USAGE
Usage: ./scripts/clean.sh [options] [repo ...]

  (no arguments)            remove every cloned repo
  repo ...                  remove only these repos, separated by spaces and/or commas:
                              ./scripts/clean.sh VanEck Tema
                              ./scripts/clean.sh VanEck,Tema
                              ./scripts/clean.sh VanEck,Tema SPDR       (names are case-insensitive)

Options:
  -p N, --parallel N, -j N, --jobs N
                            number of repos removed in parallel (default 1)
                            Also -pN, -jN, --parallel=N, --jobs=N
  -n, --dry-run             only report what would be removed and what would be kept, delete nothing
  -h, --help                show this help

Clone them again with ./scripts/install.sh
USAGE
}

die() { echo "clean.sh: $*" >&2; exit 2; }
is_number() { case "$1" in ''|*[!0-9]*|0) return 1 ;; *) return 0 ;; esac; }

JOBS=1
DRY=0
SELECTED=()
while [ $# -gt 0 ]; do
  case "$1" in
    -p|--parallel|-j|--jobs) [ $# -ge 2 ] || die "$1 expects a number"; JOBS="$2"; shift ;;
    --parallel=*|--jobs=*) JOBS="${1#*=}" ;;
    -p[0-9]*|-j[0-9]*) JOBS="${1#-?}" ;;
    -n|--dry-run) DRY=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1 (see ./scripts/clean.sh --help)" ;;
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

# cloned = a real directory (not a symlink) with its own .git
CLONED=()
for repo in "${KNOWN[@]}"; do
  [ -d "$repo/.git" ] && [ ! -L "$repo" ] && CLONED+=("$repo")
done

if [ ${#SELECTED[@]} -gt 0 ]; then
  LIST=()
  for want in "${SELECTED[@]}"; do
    lower="$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')"
    match=""
    for repo in "${KNOWN[@]}"; do
      [ "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" = "$lower" ] && match="$repo" && break
    done
    [ -n "$match" ] || die "unknown repo: $want (known: ${KNOWN[*]})"
    case " ${LIST[*]-} " in *" $match "*) continue ;; esac # a repo listed twice is removed once
    LIST+=("$match")
  done
else
  LIST=(${CLONED[@]+"${CLONED[@]}"})
fi
[ ${#LIST[@]} -gt 0 ] || { echo "Nothing to remove: no cloned repos here."; exit 0; }

# Prints one line per repo that must be kept, "<path>\t<reasons>", for the repo at $1 and for every nested repo found
# among its untracked or ignored paths, at any depth; prints nothing when all of them are safe to remove.
# Returns 1 when git itself errors somewhere (fail closed).
check_tree() {
  local dir="$1" status unpushed stash detached worktrees reasons changed nested line code path sub rc
  if ! status="$(git -C "$dir" status --porcelain --untracked-files=normal --ignored=traditional 2>&1)"; then printf '%s\t%s\n' "$dir" "git status failed: $(printf '%s' "$status" | head -1)"; return 1; fi
  if ! unpushed="$(git -C "$dir" log --branches --not --remotes --oneline 2>&1)"; then printf '%s\t%s\n' "$dir" "git log failed"; return 1; fi
  if ! stash="$(git -C "$dir" stash list 2>&1)"; then printf '%s\t%s\n' "$dir" "git stash failed"; return 1; fi
  # a commit reachable only from HEAD (made on a detached HEAD) is lost with the folder
  if ! detached="$(git -C "$dir" rev-list -n1 HEAD --not --branches --remotes 2>&1)"; then printf '%s\t%s\n' "$dir" "git rev-list failed"; return 1; fi
  # the git data of a linked worktree (.worktrees/<repo>/<task>) lies in this clone: without it the worktree is no checkout any more
  if ! worktrees="$(git -C "$dir" worktree list --porcelain 2>&1)"; then printf '%s\t%s\n' "$dir" "git worktree list failed"; return 1; fi
  reasons=""
  changed=0
  nested=()
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    code="${line:0:2}"; path="${line:3}"; path="${path%/}"
    if [ "$code" = "??" ] || [ "$code" = "!!" ]; then
      printf '%s\n' "$path" | grep -Eq "$JUNK" && continue # the owner's tooling folders and build output do not count
      [ -d "$dir/$path/.git" ] && [ ! -L "$dir/$path" ] && { nested+=("$path"); continue; } # checked on its own below
    fi
    changed=1
  done <<< "$status"
  [ "$changed" = 1 ] && reasons="uncommitted or ignored files"
  [ -n "$unpushed" ] && reasons="${reasons:+$reasons, }unpushed commits"
  [ -n "$detached" ] && reasons="${reasons:+$reasons, }detached HEAD commit"
  [ -n "$stash" ] && reasons="${reasons:+$reasons, }stash entries"
  [ "$(printf '%s\n' "$worktrees" | grep -c '^worktree ')" -gt 1 ] && reasons="${reasons:+$reasons, }linked worktrees"
  [ -n "$reasons" ] && printf '%s\t%s\n' "$dir" "$reasons"
  # a submodule or gitlink is a nested repo too
  while IFS= read -r path; do [ -n "$path" ] && [ -d "$dir/$path/.git" ] && nested+=("$path"); done < <(git -C "$dir" ls-files -s 2>/dev/null | awk '$1 == "160000" { print $4 }')
  rc=0
  for sub in ${nested[@]+"${nested[@]}"}; do
    check_tree "$dir/$sub" || rc=1
  done
  return $rc
}

# For one "<path>\t<reasons>" line: the command that shows the problem and what to do about it
explain() {
  local path="$1" reasons="$2"
  echo "          $path: $reasons"
  case "$reasons" in *"uncommitted or ignored files"*) echo "            git -C $path status --short --ignored     (commit, or delete what is not needed)";; esac
  case "$reasons" in *"unpushed commits"*)             echo "            git -C $path log --branches --not --remotes --oneline     (push, or delete the branch)";; esac
  case "$reasons" in *"detached HEAD commit"*)         echo "            git -C $path log -1 --oneline HEAD     (put it on a branch and push, or git checkout main)";; esac
  case "$reasons" in *"stash entries"*)                echo "            git -C $path stash list     (git stash pop and commit, or git stash drop)";; esac
  case "$reasons" in *"linked worktrees"*)             echo "            git -C $path worktree list     (finish the work there, then git worktree remove <folder>; a folder that is gone: git worktree prune)";; esac
  case "$reasons" in *"failed"*)                       echo "            git -C $path status     (git itself errors here: inspect by hand)";; esac
}

clean_one() {
  local repo="$1" report rc line
  if [ ! -d "$repo/.git" ] || [ -L "$repo" ]; then echo "skip    $repo (not cloned)"; return 0; fi
  report="$(check_tree "$repo")"; rc=$?
  # the repo itself is clean but something nested is not: a repo with its own clean.sh (the ETFs hub in investments) removes the
  # clean repos inside it, then the rest is reported below. When everything is clean, rm -rf of the parent takes it all
  if [ -n "$report" ] && [ $rc -eq 0 ] && ! printf '%s\n' "$report" | grep -q "^$repo	" && [ -x "$repo/scripts/clean.sh" ]; then
    if [ "$DRY" = 1 ]; then echo "dry-run $repo: would run $repo/scripts/clean.sh -p $JOBS to remove the clean repos inside"
    else
      "$repo/scripts/clean.sh" -p "$JOBS" 2>&1 | sed "s|^|  $repo> |"
      report="$(check_tree "$repo")"; rc=$?
    fi
  fi
  if [ -n "$report" ] || [ $rc -ne 0 ]; then
    echo "KEPT    $repo: unsaved work (see below), nothing deleted. Fix each line, then re-run ./scripts/clean.sh $repo, or remove it by hand: rm -rf $repo"
    while IFS=$'\t' read -r path reasons; do [ -n "$path" ] && explain "$path" "$reasons"; done <<< "$report"
    return 1
  fi
  if [ "$DRY" = 1 ]; then echo "removed $repo (dry run, nothing deleted)"; return 0; fi
  if rm -rf "$repo"; then echo "removed $repo"; else echo "FAILED  $repo (could not remove)"; return 1; fi
}
export -f check_tree explain clean_one
export JUNK DRY JOBS

LOG="$(mktemp)"; trap 'rm -f "$LOG"' EXIT
echo "Removing ${#LIST[@]} repo(s) from $(pwd) with $JOBS parallel job(s)$([ "$DRY" = 1 ] && echo ' (dry run, nothing is deleted)') ..."
printf '%s\0' "${LIST[@]}" | xargs -0 -n1 -P "$JOBS" bash -c 'clean_one "$1" || true' _ | tee "$LOG"
xargs_rc=${PIPESTATUS[1]}

removed=$(grep -c '^removed ' "$LOG"); skipped=$(grep -c '^skip ' "$LOG"); kept=$(grep -c '^KEPT ' "$LOG"); failed=$(grep -c '^FAILED ' "$LOG")
echo
echo "Done: $removed removed$([ "$DRY" = 1 ] && echo ' (dry run)'), $skipped skipped, $kept kept (unsaved work), $failed failed."
[ "$xargs_rc" -eq 0 ] || echo "clean.sh: xargs exited with $xargs_rc, some repos may not have been processed" >&2
[ $((removed + skipped + kept + failed)) -eq ${#LIST[@]} ] || { echo "clean.sh: ${#LIST[@]} repo(s) requested but $((removed + skipped + kept + failed)) reported" >&2; exit 1; }
[ $((kept + failed)) -eq 0 ] || exit 1
}
exit $?
