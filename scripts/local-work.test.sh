#!/usr/bin/env bash
# Tests that update-data.sh, update.sh and clean.sh never publish, lose or break local work (review findings IN-1 to IN-9 of
# 2026-12-23). Home: investments/scripts/local-work.test.sh, started by investments.test.ts; the same scripts are in the ETFs
# hub, SCRIPTS_DIR points at another scripts/ folder.
# Everything runs in a temp folder: made-up repos with a fake updater and local bare repos as remotes, the real clones untouched.
#   bash scripts/local-work.test.sh                  every case
#   CASES="lock stop" bash scripts/local-work.test.sh   only these (unpushed index lock follow clean ask stop tag)
#   SH=/bin/bash bash scripts/local-work.test.sh     the scripts run in another bash
# Prints "ok N - name" or "not ok N - name" per check; exit 0 when all passed, 1 when one failed, 2 when it cannot run.

set -uo pipefail
SCRIPTS="${SCRIPTS_DIR:-$(cd "$(dirname "$0")" && pwd)}"
SH="${SH:-bash}"
CASES=" ${CASES:-unpushed index lock follow clean ask stop tag} "
command -v git >/dev/null 2>&1 || { echo "git is required"; exit 2; }
command -v bun >/dev/null 2>&1 || { echo "bun is required"; exit 2; }
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.com
unset UPDATE_DATA_LIMIT UPDATE_DATA_PARALLEL UPDATE_DATA_LIST UPDATE_DATA_NO_PUSH UPDATE_DATA_WATCH UPDATE_DATA_INTERVAL UPDATE_DATA_RESERVED_FILE \
  MAX_FETCHES UPDATE_DATA_TRADINGVIEW TICKERS
export SEC_UA="Demo demo@example.com"

TMP="$(mktemp -d "${TEST_TMP:-${TMPDIR:-/tmp}}/local-work.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "${TMP:?}"' EXIT
HUB="$TMP/hub"
mkdir -p "$HUB/scripts" "$TMP/remotes" "$TMP/seed"
cp "$SCRIPTS"/{update-data,update,clean}.sh "$HUB/scripts/"
export FAKE_STARTED="$TMP/started"

N=0; FAILS=0
ok() { N=$((N + 1)); echo "ok $N - $1"; }
bad() { N=$((N + 1)); FAILS=$((FAILS + 1)); echo "not ok $N - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | head -40 | sed 's/^/    | /'; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'" "${4:-}"; fi; }
has() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then ok "$1"; else bad "$1: no line matches $3" "$2"; fi; }
hasnot() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then bad "$1: a line matches $3" "$2"; else ok "$1"; fi; }
want() { case "$CASES" in *" $1 "*) return 0 ;; esac; return 1; }

# repo <name> [plain|publish]: a data repo with a feed of three files; the updater writes FAKE_VALUE into them, one file per FAKE_SLEEP ms
repo() {
  local name="$1" lines=$'          git add api/x\n          git commit -m "chore(data): update X ETF data"'
  [ "${2:-plain}" = plain ] || lines=$'          path: api/x\n        run: bun ./scripts/update-data.ts --publish'
  git init -q --bare -b main "$TMP/remotes/$name.git"
  git init -q -b main "$TMP/seed/$name"
  mkdir -p "$TMP/seed/$name/.github/workflows" "$TMP/seed/$name/scripts" "$TMP/seed/$name/api/x"
  ( cd "$TMP/seed/$name" || exit 1
    printf '%s\n' "$lines" > .github/workflows/update-data.yml
    printf '%s\n' "import { appendFileSync, writeFileSync } from 'node:fs';" \
      "appendFileSync(process.env.FAKE_STARTED!, process.argv.slice(2).join(' ') + '\\n');" \
      "if (process.argv.length === 2) for (const n of [1, 2, 3]) {" \
      "  writeFileSync('api/x/f' + n + '.json', (process.env.FAKE_VALUE ?? 'new') + '\\n');" \
      "  await Bun.sleep(Number(process.env.FAKE_SLEEP ?? 0));" "}" > scripts/update-data.ts
    printf '%s\n' '{"name":"x","private":true}' > package.json
    for n in 1 2 3; do echo old > "api/x/f$n.json"; done
    git add -A && git commit -q -m "feat: first" && git remote add origin "$TMP/remotes/$name.git" && git push -q -u origin main
  ) >/dev/null 2>&1 || { echo "fixture failed: repo $name"; exit 2; }
  git clone -q "$TMP/remotes/$name.git" "$HUB/$name" || { echo "fixture failed: clone $name"; exit 2; }
}
# commit <folder> <subject> <file> <text>: one local commit; seed_push the same on origin
commit() { ( cd "$1" && mkdir -p "$(dirname "$3")" && echo "$4" > "$3" && git add -- "$3" && git commit -q -m "$2" ) >/dev/null 2>&1 || { echo "fixture failed: commit $2"; exit 2; }; }
seed_push() { commit "$TMP/seed/$1" "$2" "$3" "$4"; git -C "$TMP/seed/$1" push -q origin main 2>/dev/null || { echo "fixture failed: push $2"; exit 2; }; }
# squash <name> <n>: origin rewrites its last <n> commits into one
squash() { ( cd "$TMP/seed/$1" && git reset -q --soft "HEAD~$2" && git commit -q -m "chore(data): update data (squash of $2)" && git push -q --force origin main ) >/dev/null 2>&1 || { echo "fixture failed: squash $1"; exit 2; }; }
tip() { git -C "$TMP/remotes/$1.git" rev-parse main; }
subjects() { git -C "$TMP/remotes/$1.git" log --format=%s main; }
data() { ( cd / && "$SH" "$HUB/scripts/update-data.sh" "$@" 2>&1 < /dev/null ) | sed -E 's/^hub +//'; }
update() { ( cd / && "$SH" "$HUB/scripts/update.sh" -p 1 "$@" 2>&1 < /dev/null ); }
clean() { ( cd / && "$SH" "$HUB/scripts/clean.sh" "$@" 2>&1 < /dev/null ); }
# started: wait until an updater of the run is working
started() { local i; for ((i = 0; i < 300; i++)); do [ ! -s "$FAKE_STARTED" ] || return 0; sleep 0.1; done; return 1; }

if want unpushed; then
  repo Work
  commit "$HUB/Work" "feat: my unfinished work" code.txt draft
  before="$(tip Work)"
  out="$(data Work)"; code=$?
  is "IN-1: exit 1" "$code" 1 "$out"
  is "IN-1: origin did not move" "$(tip Work)" "$before" "$out"
  has "IN-1: the summary says why" "$out" '^FAILED  Work: 1 local commit\(s\) on main are not data commits: skipped'
  has "IN-1: the commit is named" "$out" 'feat: my unfinished work'
  is "IN-1: the commit is still here" "$(git -C "$HUB/Work" log -1 --format=%s)" "feat: my unfinished work"
  repo Late
  : > "$FAKE_STARTED"
  FAKE_SLEEP=1500 data Late > "$TMP/late.log" & job=$!
  started
  commit "$HUB/Late" "feat: committed during the run" code.txt draft
  wait "$job"
  hasnot "IN-1: a commit made while the updater runs is not pushed" "$(subjects Late)" 'committed during the run'
  repo Data
  commit "$HUB/Data" "chore(data): update X ETF data" api/x/f1.json local
  out="$(data Data)"; code=$?
  is "IN-1: a local data commit does not stop the run" "$code" 0 "$out"
  is "IN-1: it is pushed with the new one" "$(subjects Data | grep -c '^chore(data):')" 2 "$out"
  repo Site publish
  commit "$HUB/Site" "feat: my unfinished work" code.txt draft
  : > "$FAKE_STARTED"
  out="$(data Site)"
  has "IN-1: a repo that publishes its site is skipped too" "$out" '^FAILED  Site: 1 local commit'
  hasnot "IN-1: nothing published" "$(cat "$FAKE_STARTED")" 'publish'
fi

if want index; then
  repo Index
  echo half > "$HUB/Index/api/x/f1.json"; echo half > "$HUB/Index/api/x/added.json"; git -C "$HUB/Index" add api/x
  seed_push Index "chore(data): update data" api/x/f1.json fresh
  out="$(data Index)"; code=$?
  is "IN-2: data left in the index, origin changed the same file: exit 0" "$code" 0 "$out"
  is "IN-2: the tree is clean" "$(git -C "$HUB/Index" status --short)" ""
  is "IN-2: the leftover file is not in the commit" "$(git -C "$TMP/remotes/Index.git" ls-tree -r --name-only main | grep -c added)" 0
  echo half > "$HUB/Index/api/x/f1.json"; git -C "$HUB/Index" add api/x
  out="$(data -l 1 Index)"
  is "IN-2: a limit run leaves the tree and the index clean" "$(git -C "$HUB/Index" status --short)" "" "$out"
  # a feed that is not in HEAD yet: only the index and the folder hold it
  repo Fresh
  ( cd "$HUB/Fresh" && git rm -rq api && git commit -q -m "chore(data): drop" && git push -q origin main && mkdir -p api/x \
    && echo half > api/x/a.json && git add api && echo half2 > api/x/a.json && echo b > api/x/b.json ) 2>/dev/null
  out="$(data Fresh)"
  has "IN-2: a feed with nothing in HEAD: the leftovers are found" "$out" 'leftover data of an interrupted run'
  hasnot "IN-2: a feed with nothing in HEAD: and discarded" "$out" 'cannot discard'
fi

if want lock; then
  repo Lock
  : > "$FAKE_STARTED"
  FAKE_VALUE=first FAKE_SLEEP=1500 data Lock > "$TMP/first.log" & job=$!
  started
  out="$(FAKE_VALUE=second data Lock)"; code=$?
  is "IN-3: the second run of the same repo: exit 1" "$code" 1 "$out"
  has "IN-3: it says who works there" "$out" '^FAILED  Lock: another update-data run \(pid [0-9]+\) is working in this repo'
  wait "$job"
  has "IN-3: the first run is OK" "$(cat "$TMP/first.log")" '^OK      Lock: committed .*, pushed'
  is "IN-3: its commit holds only its own data" "$(for n in 1 2 3; do git -C "$TMP/remotes/Lock.git" show "main:api/x/f$n.json"; done | sort -u)" first
  is "IN-3: the lock is gone" "$(ls "$HUB/Lock/.git" | grep -c lock)" 0
  ln -s "999999|Thu Jan  1 00:00:00 1970" "$HUB/Lock/.git/update-data.lock"
  out="$(FAKE_VALUE=third data Lock)"; code=$?
  is "IN-3: the lock of a process that is gone is taken over" "$code" 0 "$out"
  ln -s "$$|Thu Jan  1 00:00:00 1970" "$HUB/Lock/.git/update-data.lock"
  out="$(FAKE_VALUE=fourth data Lock)"; code=$?
  is "IN-3: so is a lock whose pid now belongs to another process" "$code" 0 "$out"
  is "IN-3: no lock file stays" "$(ls "$HUB/Lock/.git" | grep -c lock)" 0
fi

if want follow; then
  for tool in update data; do
    name="Untracked-$tool"
    repo "$name"
    seed_push "$name" "chore(data): one" api/x/f1.json 1; seed_push "$name" "chore(data): two" api/x/f1.json 2
    update "$name" >/dev/null
    echo mine > "$HUB/$name/notes.md"
    commit "$TMP/seed/$name" "chore(data): three" notes.md theirs; squash "$name" 3
    head="$(git -C "$HUB/$name" rev-parse HEAD)"
    out="$($tool "$name")"; code=$?
    is "IN-4 $tool: an untracked file is in the way of the squash: exit 1" "$code" 1 "$out"
    is "IN-4 $tool: the file is kept" "$(cat "$HUB/$name/notes.md")" mine
    is "IN-4 $tool: the clone did not move" "$(git -C "$HUB/$name" rev-parse HEAD)" "$head"
    has "IN-4 $tool: the file is named" "$out" 'lie here untracked, nothing was changed: notes.md'
    [ "$tool" = data ] || has "IN-4 update: how to keep it" "$out" "Keep them: +git -C $name stash push -u"
    mv "$HUB/$name/notes.md" "$TMP/notes-$tool.md"
    out="$($tool "$name")"; code=$?
    is "IN-4 $tool: without the file the squash is followed" "$code" 0 "$out"
    has "IN-4 $tool: and called a squash" "$out" 'rewritten by a data squash \(every local commit was on origin/main before\)'
  done
  # the first fetch of a fresh clone already brings the squash: the tip it cloned is only the old side of the reflog
  repo Cloned
  seed_push Cloned "chore(data): one" api/x/f1.json 1; seed_push Cloned "chore(data): two" api/x/f1.json 2
  mv "$HUB/Cloned" "$TMP/first-clone"; git clone -q "$TMP/remotes/Cloned.git" "$HUB/Cloned"
  squash Cloned 2
  out="$(update Cloned)"
  has "IN-8: a squash right after the clone is a squash" "$out" 'rewritten by a data squash \(every local commit was on origin/main before\)'
  # origin only moved on
  repo Moved
  commit "$HUB/Moved" "chore(data): update X ETF data" api/x/f1.json local
  seed_push Moved "fix: code" code.txt fix
  out="$(update Moved)"; code=$?
  is "IN-8: a local data commit, a plain commit on origin: exit 0" "$code" 0 "$out"
  hasnot "IN-8: not called a squash" "$out" 'rewritten'
  is "IN-8: the data commit is kept on top of origin" "$(git -C "$HUB/Moved" log --format=%s -2 | paste -sd, -)" "chore(data): update X ETF data,fix: code"
  is "IN-8: the data is the local one" "$(cat "$HUB/Moved/api/x/f1.json")" local
  seed_push Moved "chore(data): newer" api/x/f1.json newer
  out="$(update Moved)"; code=$?
  is "IN-8: origin changed the same data file: exit 0" "$code" 0 "$out"
  is "IN-8: at the tip of origin" "$(git -C "$HUB/Moved" rev-parse HEAD)" "$(tip Moved)"
  has "IN-8: the dropped commit is named" "$out" 'dropped, still in git reflog: [0-9a-f]+ chore\(data\): update X ETF data'
  hasnot "IN-8: not called a squash either" "$out" 'rewritten'
  commit "$HUB/Moved" "feat: mine" mine.txt mine
  seed_push Moved "fix: more" code.txt more
  out="$(update Moved)"; code=$?
  is "IN-8: a local code commit is left alone: exit 1" "$code" 1 "$out"
  is "IN-8: it is still the tip" "$(git -C "$HUB/Moved" log -1 --format=%s)" "feat: mine"
fi

if want clean; then
  repo ARK
  git -C "$HUB/ARK" worktree add -q --detach "$TMP/linked" 2>/dev/null
  commit "$TMP/linked" "feat: in the worktree" w.txt w
  out="$(clean ARK)"; code=$?
  is "IN-5: a clone with a linked worktree: exit 1" "$code" 1 "$out"
  has "IN-5: kept, with the reason" "$out" 'ARK: linked worktrees'
  is "IN-5: the worktree still works" "$(git -C "$TMP/linked" log -1 --format=%s 2>&1)" "feat: in the worktree"
  git -C "$HUB/ARK" worktree remove --force "$TMP/linked"
  out="$(clean ARK)"; code=$?
  is "IN-5: without it the clone is removed" "$code $([ -e "$HUB/ARK" ] && echo there || echo gone)" "0 gone" "$out"
fi

if want ask; then
  if command -v python3 >/dev/null 2>&1; then
    repo Ask
    # a pseudo terminal with an empty home folder: the question must be on it before anything is typed
    out="$(env -u SEC_UA HOME="$TMP/home" python3 -I - "$SH" "$HUB/scripts/update-data.sh" <<'PY'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], [sys.argv[1], sys.argv[2], '--no-push', 'Ask'])
seen, asked, end = b'', False, time.time() + 60
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try: part = os.read(fd, 4096)
        except OSError: break
        if not part: break
        seen += part
    if not asked and b'saved once in' in seen:
        asked = True
        print('asked before the answer')
        os.write(fd, b'Demo demo@example.com\n')
else:
    os.kill(pid, 15) # no end in 60 s: it still waits for an answer
print(seen.decode(errors='replace'))
print('exit', os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
)"
    has "IN-6: the question is on the terminal before the answer" "$out" '^asked before the answer$'
    is "IN-6: the answer is saved" "$(cat "$TMP/home/.config/daggerok/sec-ua" 2>/dev/null)" "Demo demo@example.com" "$out"
    has "IN-6: the run goes on" "$out" '^exit 0$'
  else echo "skip - IN-6 needs python3"; fi
fi

if want stop; then
  repo Stop; repo Stop2
  for args in "-p 1 Stop" "-p 2 Stop Stop2" "--watch -p 1 Stop"; do
    : > "$FAKE_STARTED"
    before="$(tip Stop)"
    # shellcheck disable=SC2086
    ( cd / && FAKE_VALUE="$args" FAKE_SLEEP=1500 exec "$SH" "$HUB/scripts/update-data.sh" $args > "$TMP/stop.log" 2>&1 < /dev/null ) & job=$!
    started
    kill -TERM "$job"; at=$SECONDS; wait "$job"; code=$?
    is "IN-7 $args: kill <pid> ends the run at once" "$((SECONDS - at < 4))" 1
    case "$args" in *watch*) is "IN-7 $args: exit 0" "$code" 0 ;; *) is "IN-7 $args: exit 130" "$code" 130 ;; esac
    has "IN-7 $args: says so" "$(cat "$TMP/stop.log")" 'stopped'
    sleep 6
    is "IN-7 $args: nothing was pushed later" "$(tip Stop)" "$before"
    is "IN-7 $args: nothing was committed later" "$(git -C "$HUB/Stop" rev-parse HEAD)" "$before"
    is "IN-7 $args: no process of the run is left" "$(pgrep -f "$HUB/scripts/update-data.sh" | wc -l | tr -d ' ')" 0
  done
  out="$(data Stop)"; code=$?
  is "IN-7: the next run cleans up and goes through" "$code" 0 "$out"
fi

if want tag; then
  repo Tag
  git -C "$TMP/seed/Tag" tag v1; git -C "$TMP/seed/Tag" push -q origin v1
  update Tag >/dev/null
  seed_push Tag "fix: code" code.txt fix
  git -C "$TMP/seed/Tag" tag -f v1 >/dev/null; git -C "$TMP/seed/Tag" push -q --force origin v1
  out="$(update Tag)"; code=$?
  is "IN-9: a tag moved on origin: exit 1" "$code" 1 "$out"
  has "IN-9: the tag is named" "$out" 'Why: +1 tag\(s\) were moved on origin and point at another commit here: v1$'
  hasnot "IN-9: the network and the SSH key are not blamed" "$out" 'SSH key|ssh -T'
  git -C "$HUB/Tag" fetch -pat --force >/dev/null 2>&1
  out="$(update Tag)"; code=$?
  is "IN-9: the printed command solves it" "$code" 0 "$out"
  mv "$TMP/remotes/Tag.git" "$TMP/remotes/Gone.git"
  has "IN-9: an unreachable origin still blames the connection" "$(update Tag)" 'could not fetch from origin'
fi

echo "$N checks, $FAILS failed"
[ "$FAILS" -eq 0 ]
