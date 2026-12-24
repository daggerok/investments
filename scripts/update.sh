#!/usr/bin/env bash
# Update the repos cloned in the investments folder (the parent of scripts/): ETFs hub, Stocks and the ETF brands.
# Fetch with prune and tags, switch to main (or master) whatever branch the repo is on (the current feature branch is left;
# commit or stash first, a dirty tree that conflicts makes the checkout fail), and pull it fast-forward only.
# A branch that origin rewrote with a data squash is followed by a reset when nothing local can be lost, local data commits are
# rebased when origin only moved on (follow_squashed).
# Output streams live with one job; with several jobs each repo's block is printed as soon as it finishes.
# A failed repo gets a "Why" line and the commands to look at it, keep the local work or throw it away (explain_*),
# under its own block and again in the summary at the end. The same code is in the workspace scripts/update.sh.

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

Per repo: git fetch -pat, switch to main (or master), git pull --ff-only. Nothing local is ever thrown away,
except local chore(data): commits of a clean clone when origin was squashed or changed the same data files.

When a repo fails, its block and the summary at the end say why and what to type, for example:
  FAILED: VanEck (exit 1)
    Why:        main is 27 commit(s) behind origin/main, but 63 file(s) changed here and never committed ...
    Look:       git -C VanEck status --short; git -C VanEck diff --stat
    Keep them:  git -C VanEck stash push -u -m update.sh && ./scripts/update.sh VanEck
    Throw away: git -C VanEck restore -- api && ./scripts/update.sh VanEck
The other cases: uncommitted changes on a feature branch block the switch to main; local commits origin never
had (diverged); untracked files that the new commits add; a tag moved on origin; no network or no SSH key.
Exit code 1 when any repo failed, 2 on a wrong argument.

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

# --- explaining a failure: every failed repo gets a "Why" line and the commands to look at it and fix it. They are
# printed under the repo's own output and again in the summary at the end (from $OUT/<key>.why), so the owner never has
# to read 63 lines of git output to learn what happened and what to type next

# the file name of a repo's output in $OUT: ETFs/VanEck -> ETFs_VanEck
keyof() { printf '%s' "$1" | sed 's/_/__/g; s|/|_|g'; }
# "Why:" and "<label>: <command>" lines, on screen and into the repo's .why file
why() { printf '  %-12s%s\n' "Why:" "$*" | tee -a "$WHY"; }
fix() { local label="$1"; shift; printf '  %-12s%s\n' "$label:" "$*" | tee -a "$WHY"; }
note() { printf '  %-12s%s\n' "" "$*" | tee -a "$WHY"; }
# git's own output, cut to N lines (git lists every file it refuses to touch: 63 lines say nothing more than 3)
show_git() {
  local n="$1" text="$2" total
  # the hints, the "From <url>" and "* branch" lines and git's own file lists add nothing to what follows
  text="$(printf '%s\n' "$text" | grep -vE '^(hint:|From |[[:space:]]*\* branch )' | sed '/^$/d')"
  [ -n "$text" ] || return 0
  total=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
  printf '%s\n' "$text" | head -n "$n" | sed 's/^/  git| /'
  [ "$total" -le "$n" ] || echo "  git| ... $((total - n)) more lines"
}
# the files git names with a leading tab in an error ("would be overwritten by merge:")
named_files() { local tab=$'\t'; printf '%s\n' "$1" | grep "^$tab" | sed "s/^$tab//"; }
# "a, b, c (+60 more)" out of a newline separated list
first_of() {
  local list="$1" total
  total=$(printf '%s\n' "$list" | grep -c .)
  printf '%s' "$(printf '%s\n' "$list" | head -n 3 | paste -sd, - | sed 's/,/, /g')"
  [ "$total" -le 3 ] || printf ' (+%d more)' $((total - 3))
}
# the top folder all the listed paths share (api for api/cache.json and api/charts/AAPL.json), else "."
common_top() {
  local tops
  tops=$(printf '%s\n' "$1" | grep . | awk -F/ 'NF > 1 {print $1; next} {print "."}' | sort -u)
  if [ "$(printf '%s\n' "$tops" | grep -c .)" = 1 ]; then printf '%s' "$tops"; else printf '.'; fi
}

# the pull refused while the branch is only behind: local changes are in the way of the new commits
explain_blocked() {
  local repo="$1" target="$2" behind="$3" out="$4" files n top
  files="$(named_files "$out")"
  n=$(printf '%s\n' "$files" | grep -c .)
  if [ "$n" -eq 0 ]; then
    why "git pull --ff-only failed: $(printf '%s\n' "$out" | grep -E '^(error|fatal):' | head -1)"
    fix "Look" "git -C $repo status; git -C $repo pull --ff-only origin $target"
    return
  fi
  top="$(common_top "$files")"
  # what to restore or clean: the named files when few, else the folder they all share, else everything
  if [ "$n" -le 5 ]; then top="$(printf '%s\n' "$files" | while IFS= read -r f; do printf '%q ' "$f"; done)"; top="${top% }"; fi
  if printf '%s\n' "$out" | grep -q 'untracked working tree files'; then
    why "$target is $behind commit(s) behind origin/$target, and those commits add $n file(s) that already lie here untracked: $(first_of "$files")"
    fix "Look" "git -C $repo status --short --untracked-files=all -- $top"
    fix "Keep them" "git -C $repo stash push -u -m update.sh && ./scripts/update.sh $repo   (back later: git -C $repo stash pop)"
    fix "Throw away" "git -C $repo clean -f -- $top && ./scripts/update.sh $repo   (preview first: git -C $repo clean -n -- $top)"
  else
    why "$target is $behind commit(s) behind origin/$target, but $n file(s) changed here and never committed are changed by those commits too: $(first_of "$files")"
    [ "$(common_top "$files")" = "." ] || note "all of them are under $top/: often the output of a local run (fetcher, data updater) that origin has newer by now"
    fix "Look" "git -C $repo status --short; git -C $repo diff --stat"
    fix "Keep them" "git -C $repo stash push -u -m update.sh && ./scripts/update.sh $repo   (back later: git -C $repo stash pop)"
    fix "Throw away" "git -C $repo restore -- $top && ./scripts/update.sh $repo"
  fi
}

# the branch and origin both have commits the other lacks, and follow_squashed found it unsafe to reset
explain_diverged() {
  local repo="$1" target="$2" ahead="$3" behind="$4" dirty
  dirty=$(git status --porcelain | grep -c .)
  why "$target has $ahead commit(s) that origin/$target never had, and origin/$target has $behind new one(s): a fast-forward is impossible, nothing was changed"
  git log --format='%h %ad %an: %s' --date=short "origin/$target..HEAD" | head -n 5 | while IFS= read -r line; do note "only here: $line"; done
  [ "$ahead" -le 5 ] || note "only here: ... $((ahead - 5)) more"
  [ "$dirty" -eq 0 ] || note "and $dirty uncommitted change(s): git -C $repo status --short"
  fix "Look" "git -C $repo log --stat origin/$target..$target"
  fix "Keep them" "git -C $repo rebase origin/$target, then push them or open a PR$([ "$dirty" -eq 0 ] || echo " (stash the uncommitted changes first)")"
  fix "Drop them" "git -C $repo reset --hard origin/$target && ./scripts/update.sh $repo   (they stay in git -C $repo reflog for 90 days$([ "$dirty" -eq 0 ] || echo "; this also throws away the $dirty uncommitted change(s)"))"
}

# the fetch refused a tag that points at another commit on origin: neither the network nor the SSH key
explain_moved_tags() {
  local repo="$1" tags first
  tags="$(printf '%s\n' "$2" | sed -nE 's/^ ! \[rejected\] +([^ ]+) +-> .*would clobber existing tag.*/\1/p')"
  [ -n "$tags" ] || return 1
  first="$(printf '%s\n' "$tags" | head -n 1)"
  why "$(printf '%s\n' "$tags" | grep -c .) tag(s) were moved on origin and point at another commit here: $(first_of "$tags")"
  fix "Look" "git -C $repo rev-parse $first; git -C $repo ls-remote --tags origin $first"
  fix "Take it" "git -C $repo fetch -pat --force && ./scripts/update.sh $repo"
  fix "Keep yours" "git -C $repo tag $first-local $first   (first, then the line above)"
}

run_repo() {
  repo="$1"
  echo "========================================"
  echo "Processing repository: $repo"
  echo "========================================"
  (
    cd "$repo" || exit 1
    WHY="$OUT/$(keyof "$repo").why"; : > "$WHY"
    echo "Fetching with prune and tags..."
    if ! out="$(git fetch -pat 2>&1)"; then
      show_git 6 "$out"
      explain_moved_tags "$repo" "$out" && exit 1
      why "could not fetch from origin $(git remote get-url origin): no network, no SSH key loaded, or no access to the repo"
      fix "Look" "git -C $repo fetch -pat"
      fix "Check" "ssh -T git@github.com   (should answer with your GitHub name)"
      exit 1
    fi
    show_git 20 "$out"
    target=""
    if git show-ref --verify --quiet refs/heads/main || git show-ref --verify --quiet refs/remotes/origin/main; then target="main"
    elif git show-ref --verify --quiet refs/heads/master || git show-ref --verify --quiet refs/remotes/origin/master; then target="master"; fi
    if [ -z "$target" ]; then echo "Warning: neither main nor master found, skipping."; exit 0; fi
    current="$(git branch --show-current)"
    [ "$current" = "$target" ] || echo "Currently on '${current:-detached HEAD}': switching to $target..."
    echo "Checking out $target..."
    if ! out="$(git checkout "$target" 2>&1)"; then
      show_git 8 "$out"
      files="$(named_files "$out")"
      why "it is on '${current:-detached HEAD}' with uncommitted changes that switching to $target would overwrite${files:+: $(first_of "$files")}"
      fix "Look" "git -C $repo status --short"
      fix "Keep them" "commit them on '${current:-detached HEAD}', or git -C $repo stash push -u -m update.sh, then ./scripts/update.sh $repo"
      exit 1
    fi
    # git checkout lists every modified file (M<tab>path): print their count instead
    changed=$(printf '%s\n' "$out" | grep -cE $'^[MADRCTU?]{1,2}\t')
    printf '%s\n' "$out" | grep -vE $'^[MADRCTU?]{1,2}\t|^  \\(use "git' | sed '/^$/d'
    [ "$changed" -eq 0 ] || echo "$changed uncommitted change(s) here: git -C $repo status --short"
    if ! git rev-parse -q --verify "refs/remotes/origin/$target" >/dev/null; then
      why "origin has no $target branch (only the local one exists)"
      fix "Look" "git -C $repo branch -a"
      exit 1
    fi
    behind=$(git rev-list --count "HEAD..origin/$target")
    ahead=$(git rev-list --count "origin/$target..HEAD")
    old=$(git rev-parse --short HEAD)
    echo "Pulling $target (fast-forward only)..."
    if out="$(git pull --ff-only --no-stat origin "$target" 2>&1)"; then
      new=$(git rev-parse --short HEAD)
      if [ "$old" = "$new" ]; then echo "Already up to date."; else echo "Updated $old..$new: $(git rev-list --count "$old..$new") new commit(s)."; fi
      [ "$ahead" -eq 0 ] || echo "Note: $ahead local commit(s) not on origin/$target yet: git -C $repo log origin/$target..$target"
      exit 0
    fi
    show_git 4 "$out"
    if [ "$ahead" -eq 0 ]; then explain_blocked "$repo" "$target" "$behind" "$out"; exit 1; fi
    # diverged: origin may have rewritten the branch with a data squash
    follow_squashed "$target" && exit 0
    if [ -n "$FOLLOW_BLOCKED" ]; then explain_blocked "$repo" "$target" "$behind" "$FOLLOW_BLOCKED"; exit 1; fi
    explain_diverged "$repo" "$target" "$ahead" "$behind"
    exit 1
  )
  code=$?
  if [ $code -eq 0 ]; then echo "OK: $repo"; else echo "FAILED: $repo (exit $code)"; fi
  echo
  return $code
}

# one job: stream git output live; several jobs: print each repo's block as soon as it finishes
update_one() {
  repo="$1"
  key="$(keyof "$repo")"
  if [ "$JOBS" -eq 1 ]; then
    run_repo "$repo" 2>&1 | tee "$OUT/$key.log"
    code=${PIPESTATUS[0]}
  else
    run_repo "$repo" > "$OUT/$key.log" 2>&1
    code=$?
    cat "$OUT/$key.log"
  fi
  echo "$code" > "$OUT/$key.code"
  return $code
}
export -f keyof why fix note show_git named_files first_of common_top explain_blocked explain_diverged explain_moved_tags known_tips follow_reset follow_squashed run_repo update_one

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
  echo
  echo "Failed repos, why, and what to type (from $(pwd)):"
  for f in "$OUT"/*.code; do
    grep -q '^0$' "$f" && continue
    b="$(basename "$f" .code)"
    echo
    grep -h '^FAILED: ' "$OUT/$b.log" | head -1
    if [ -s "$OUT/$b.why" ]; then cat "$OUT/$b.why"; else echo "  Why:        no explanation recorded: read this repo's block above"; fi
  done
  exit 1
fi
}
exit $?
