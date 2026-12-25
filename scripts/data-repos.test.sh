#!/usr/bin/env bash
# Tests of the investments scripts for the data repos (pattern data-repo, plan heavy-data-repos-c1e52183 section 9.3):
# install.sh, update.sh, clean.sh. Home: investments/scripts/data-repos.test.sh, started by investments.test.ts
# Everything runs in a temp folder with local bare repos as remotes: no network, no GitHub, the real clones untouched.
# The scripts under test are copied from the scripts/ folder this file lies in (SCRIPTS_ROOT points at another root).
#   bash scripts/data-repos.test.sh                  every case
#   CASES="update" bash scripts/data-repos.test.sh   only these (install update clean)
# The resolver is node_modules/scores-core/data-deps.ts of investments (DATA_DEPS points at another file).
# Prints "ok N - name" or "not ok N - name" per check; exit 0 when all passed, 1 when one failed, 2 when it cannot run.

set -uo pipefail
ROOT="${SCRIPTS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
DATA_DEPS="${DATA_DEPS:-$ROOT/node_modules/scores-core/data-deps.ts}"
CASES=" ${CASES:-install update clean} "
command -v git >/dev/null 2>&1 || { echo "git is required"; exit 2; }
command -v bun >/dev/null 2>&1 || { echo "bun is required"; exit 2; }
[ -f "$DATA_DEPS" ] || { echo "the resolver is missing: $DATA_DEPS (bun install, package.json pins scores-core)"; exit 2; }
[ -f "$ROOT/scripts/install.sh" ] || { echo "no scripts/ below $ROOT"; exit 2; }
export DATA_DEPS
# no global git config and a fixed identity: the same result on every machine
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.com

TMP="$(mktemp -d "${TEST_TMP:-${TMPDIR:-/tmp}}/data-repos.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
INV="$TMP/investments"
mkdir -p "$INV" "$TMP/remotes" "$TMP/seed"
cp -R "$ROOT/scripts" "$INV/scripts"
# a package.json with the map and no packages: bun i -E of install.sh then needs no network
printf '%s\n' '{"name":"investments-test","private":true,"dataDeps":{"reads":["stocks-scores"]}}' > "$INV/package.json"

N=0; FAILS=0
ok() { N=$((N + 1)); echo "ok $N - $1"; }
bad() { N=$((N + 1)); FAILS=$((FAILS + 1)); echo "not ok $N - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | head -40 | sed 's/^/    | /'; }
# is <name> <got> <expected>; has / hasnot <name> <text> <extended regex a line must (not) match>
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
has() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then ok "$1"; else bad "$1: no line matches $3" "$2"; fi; }
hasnot() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then bad "$1: a line matches $3" "$2"; else ok "$1"; fi; }
want() { case "$CASES" in *" $1 "*) return 0 ;; esac; return 1; }

# remote <name> [<file> <one line of content>]...: the bare repo remotes/<name>.git with one commit on main (seed/<name> pushes to it)
remote() {
  local name="$1"; shift
  git init -q --bare -b main "$TMP/remotes/$name.git"
  git init -q -b main "$TMP/seed/$name"
  ( cd "$TMP/seed/$name" || exit 1
    while [ $# -gt 1 ]; do mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; shift 2; done
    git add -A && git commit -q -m "feat: first" && git remote add origin "$TMP/remotes/$name.git" && git push -q -u origin main
  ) >/dev/null 2>&1 || { echo "fixture failed: remote $name"; exit 2; }
}
# push_data <name> <text>: one more chore(data): commit on the remote
push_data() { ( cd "$TMP/seed/$1" && echo "$2" >> data.txt && git add -A && git commit -q -m "chore(data): update data" && git push -q origin main ) >/dev/null 2>&1 || { echo "fixture failed: push_data $1"; exit 2; }; }
# squash_remote <name>: the remote rewrites its last two commits into one, as the data squash of data-commit.ts does
squash_remote() { ( cd "$TMP/seed/$1" && git reset -q --soft HEAD~2 && git commit -q -m "chore(data): update data" && git push -q --force origin main ) >/dev/null 2>&1 || { echo "fixture failed: squash_remote $1"; exit 2; }; }
tip() { git -C "$TMP/remotes/$1.git" rev-parse main; }
# clone <name> <folder>: the clone is there (made with plain git when a case runs alone)
clone() { [ -d "$2/.git" ] || git clone -q "$TMP/remotes/$1.git" "$2" || { echo "fixture failed: clone $1"; exit 2; }; }

remote stocks-scores package.json '{"name":"stocks-scores","dataDeps":{"item":"stocks-scores","reads":["Stocks"]}}' scripts/item.ts "export const ITEM = 'stocks-scores';"
REPOS="$(grep -m1 '^REPOS=(' "$INV/scripts/install.sh" | sed 's/^REPOS=(\(.*\))$/\1/')"

if want install; then
  # shellcheck disable=SC2086
  for name in $REPOS; do remote "$name" README.md "$name"; done
  is "install.sh: REPOS still has 31 names, no data repo among them" "$(printf '%s\n' $REPOS | grep -c .) $(printf '%s\n' $REPOS | grep -c 'scores')" "31 0"
  is "clean.sh: its REPOS is the same list" "$(grep -m1 '^REPOS=(' "$INV/scripts/clean.sh")" "$(grep -m1 '^REPOS=(' "$INV/scripts/install.sh")"
  out="$(cd / && INSTALL_PREFIX="$TMP/remotes/" bash "$INV/scripts/install.sh" -p 4 2>&1)"; code=$?
  is "install.sh: exit 0" "$code" 0
  has "install.sh: the 31 repos of REPOS are cloned" "$out" '^Done: 31 cloned, 0 skipped, 0 failed\.$'
  has "install.sh: the data repo package.json reads is cloned" "$out" '^cloned  stocks-scores$'
  is "install.sh: stocks-scores is a git clone" "$([ -d "$INV/stocks-scores/.git" ] && echo yes || echo no)" yes
  out="$(cd / && INSTALL_PREFIX="$TMP/remotes/" bash "$INV/scripts/install.sh" -p 4 2>&1)"; code=$?
  is "install.sh, second run: exit 0" "$code" 0
  has "install.sh, second run: the data repo is skipped" "$out" '^skip    stocks-scores \(already cloned\)$'
  hasnot "install.sh, second run: nothing is cloned" "$out" '^cloned '
  rm -rf "$INV/stocks-scores"
  out="$(cd / && INSTALL_PREFIX="$TMP/remotes/" bash "$INV/scripts/install.sh" Stocks 2>&1)"; code=$?
  is "install.sh with a repo name: exit 0" "$code" 0
  hasnot "install.sh with a repo name: the data repos are left alone" "$out" 'stocks-scores'
  rm -rf "$INV/stocks-scores"
  out="$(cd / && INSTALL_PREFIX="$TMP/remotes/" bash "$INV/scripts/install.sh" Stocks-Scores 2>&1)"; code=$?
  is "install.sh with a data repo name: exit 0" "$code" 0
  has "install.sh with a data repo name: it is cloned" "$out" '^cloned  stocks-scores$'
  has "install.sh with a data repo name: nothing else" "$out" '^Done: 1 cloned, 0 skipped, 0 failed\.$'
  out="$(cd / && DATA_DEPS="$TMP/nope.ts" INSTALL_PREFIX="$TMP/remotes/" bash "$INV/scripts/install.sh" -p 4 2>&1)"; code=$?
  is "install.sh without the resolver: exit 0" "$code" 0
  is "install.sh without the resolver: one note line" "$(printf '%s\n' "$out" | grep -c '^note    ')" 1
fi

if want update; then
  clone stocks-scores "$INV/stocks-scores"
  push_data stocks-scores one
  out="$(cd / && bash "$INV/scripts/update.sh" -p 1 stocks-scores 2>&1)"; code=$?
  is "update.sh, clone behind: exit 0" "$code" 0
  has "update.sh, clone behind: pulled" "$out" '^Updated [0-9a-f]+\.\.[0-9a-f]+: 1 new commit\(s\)\.$'
  has "update.sh, clone behind: OK line" "$out" '^OK: stocks-scores$'
  is "update.sh, clone behind: at the tip of the remote" "$(git -C "$INV/stocks-scores" rev-parse HEAD)" "$(tip stocks-scores)"
  push_data stocks-scores two
  bash "$INV/scripts/update.sh" -p 1 stocks-scores >/dev/null 2>&1
  squash_remote stocks-scores
  out="$(cd / && bash "$INV/scripts/update.sh" -p 1 stocks-scores 2>&1)"; code=$?
  is "update.sh, remote squashed its data commits: exit 0" "$code" 0
  has "update.sh, remote squashed: the squash is followed" "$out" '^origin/main was rewritten by a data squash .*: following it with git reset --keep origin/main$'
  is "update.sh, remote squashed: at the tip of the remote" "$(git -C "$INV/stocks-scores" rev-parse HEAD)" "$(tip stocks-scores)"
fi

if want clean; then
  clone stocks-scores "$INV/stocks-scores"
  out="$(cd / && bash "$INV/scripts/clean.sh" -n 2>&1)"
  has "clean.sh -n: the data repo is one of the clones" "$out" '^removed stocks-scores \(dry run, nothing deleted\)$'
  echo demo > "$INV/stocks-scores/demo.txt"
  out="$(cd / && bash "$INV/scripts/clean.sh" stocks-scores 2>&1)"; code=$?
  is "clean.sh, unsaved work in the data repo: exit 1" "$code" 1
  has "clean.sh, unsaved work in the data repo: kept" "$out" '^KEPT    stocks-scores: unsaved work'
  is "clean.sh, unsaved work in the data repo: nothing deleted" "$([ -f "$INV/stocks-scores/demo.txt" ] && echo yes || echo no)" yes
  rm "$INV/stocks-scores/demo.txt"
  out="$(cd / && DATA_DEPS="$TMP/nope.ts" bash "$INV/scripts/clean.sh" stocks-scores 2>&1)"; code=$?
  is "clean.sh without the resolver: the name is unknown, exit 2" "$code" 2
  has "clean.sh without the resolver: says so" "$out" '^clean.sh: unknown repo: stocks-scores \(known: '
  out="$(cd / && bash "$INV/scripts/clean.sh" stocks-scores 2>&1)"; code=$?
  is "clean.sh, clean data repo: exit 0" "$code" 0
  has "clean.sh, clean data repo: removed" "$out" '^removed stocks-scores$'
  is "clean.sh, clean data repo: the folder is gone" "$([ -e "$INV/stocks-scores" ] && echo yes || echo no)" no
fi

echo "$N checks, $FAILS failed"
[ "$FAILS" -eq 0 ]
