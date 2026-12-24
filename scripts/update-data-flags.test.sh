#!/usr/bin/env bash
# Tests of the flags of scripts/update-data.sh (plan update-data-flags, phase 7): -l N (limit, for tests), -p N (parallel),
# --list, --no-push, --watch, --interval, -h and their environment variables UPDATE_DATA_LIMIT, UPDATE_DATA_PARALLEL, UPDATE_DATA_LIST and
# UPDATE_DATA_NO_PUSH. Home: investments/scripts/update-data-flags.test.sh, started by investments.test.ts; the same
# script is ETFs/scripts/update-data.sh (UPDATE_DATA_SH points at another copy).
# Everything runs in a temp folder: made-up repos with a fake scripts/update-data.ts and local bare repos as remotes, so
# no updater of a real repo starts, nothing is fetched and the real clones are untouched.
#   bash scripts/update-data-flags.test.sh
# Prints "ok N - name" or "not ok N - name" per check; exit 0 when all passed, 1 when one failed, 2 when it cannot run.

set -uo pipefail
SH="${UPDATE_DATA_SH:-$(cd "$(dirname "$0")" && pwd)/update-data.sh}"
command -v git >/dev/null 2>&1 || { echo "git is required"; exit 2; }
command -v bun >/dev/null 2>&1 || { echo "bun is required"; exit 2; }
[ -f "$SH" ] || { echo "no script to test: $SH"; exit 2; }
# no global git config and a fixed identity: the same result on every machine
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.com
# the flags under test come only from the command lines below
unset UPDATE_DATA_LIMIT UPDATE_DATA_PARALLEL UPDATE_DATA_LIST UPDATE_DATA_NO_PUSH UPDATE_DATA_WATCH UPDATE_DATA_INTERVAL UPDATE_DATA_RESERVED_FILE MAX_FETCHES \
  UPDATE_DATA_TRADINGVIEW TICKERS CI GITHUB_ACTIONS
export SEC_UA="Demo demo@example.com"

TMP="$(mktemp -d "${TEST_TMP:-${TMPDIR:-/tmp}}/update-data-flags.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
INV="$TMP/investments"
mkdir -p "$INV/scripts" "$TMP/remotes" "$TMP/seed"
cp "$SH" "$INV/scripts/update-data.sh"
CALLS="$TMP/calls.log"; : > "$CALLS"
export FAKE_CALLS="$CALLS"

N=0; FAILS=0
ok() { N=$((N + 1)); echo "ok $N - $1"; }
bad() { N=$((N + 1)); FAILS=$((FAILS + 1)); echo "not ok $N - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | head -40 | sed 's/^/    | /'; }
# is <name> <got> <expected>; has / hasnot <name> <text> <extended regex a line must (not) match>
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
has() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then ok "$1"; else bad "$1: no line matches $3" "$2"; fi; }
hasnot() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then bad "$1: a line matches $3" "$2"; else ok "$1"; fi; }

# repo <name> <workflow lines> <updater body>: a made-up data repo in $INV, cloned from a local bare remote
repo() {
  local name="$1" workflow="$2" updater="$3"
  git init -q --bare -b main "$TMP/remotes/$name.git"
  git init -q -b main "$TMP/seed/$name"
  mkdir -p "$TMP/seed/$name/.github/workflows" "$TMP/seed/$name/scripts"
  ( cd "$TMP/seed/$name" || exit 1
    printf '%s\n' "$workflow" > .github/workflows/update-data.yml
    printf '%s\n' "$updater" > scripts/update-data.ts
    printf '%s\n' "await Bun.write(process.env.FAKE_CALLS + '.commit', 'data-commit.ts ran');" > scripts/data-commit.ts
    printf '%s\n' "{\"name\":\"$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')\",\"private\":true}" > package.json
    printf '%s\n' node_modules/ api/stocks/ > .gitignore
    git add -A && git commit -q -m "feat: first" && git remote add origin "$TMP/remotes/$name.git" && git push -q -u origin main
  ) >/dev/null 2>&1 || { echo "fixture failed: repo $name"; exit 2; }
  git clone -q "$TMP/remotes/$name.git" "$INV/$name" || { echo "fixture failed: clone $name"; exit 2; }
}
# the fake updater: logs its arguments and MAX_FETCHES, then writes a changed and a new file into its feed
updater() { # $1: the feed folder
  printf '%s\n' "import { appendFileSync, mkdirSync, writeFileSync } from 'node:fs';" \
    "appendFileSync(process.env.FAKE_CALLS!, \`\${process.cwd().split('/').pop()} \${process.argv.slice(2).join(' ') || '(run)'} MAX_FETCHES=\${process.env.MAX_FETCHES ?? ''}\\n\`);" \
    "// '--prune' is supported, like the Stocks updater" \
    "if (process.env.FAKE_SLEEP) await Bun.sleep(Number(process.env.FAKE_SLEEP));" \
    "if (process.argv.length === 2) { mkdirSync('$1', { recursive: true }); writeFileSync('$1/data.json', String(Date.now())); writeFileSync('$1/new-' + Date.now() + '.json', '1'); }"
}
repo Shared "          bun ./scripts/data-commit.ts api/shared" "$(updater api/shared)"
( cd "$INV/Shared" && mkdir -p api/shared && echo old > api/shared/data.json && git add -A && git commit -q -m "chore(data): first" && git push -q origin main ) >/dev/null 2>&1
repo Plain "$(printf '%s\n' '          git add api/plain' '          git commit -m "chore(data): update Plain ETF data"')" "$(updater api/plain)"
( cd "$INV/Plain" && mkdir -p api/plain && echo old > api/plain/data.json && git add -A && git commit -q -m "chore(data): first" && git push -q origin main ) >/dev/null 2>&1
repo Stocks "$(printf '%s\n' '          path: api/stocks' '        run: bun ./scripts/update-data.ts --publish --no-build')" "$(updater api/stocks)"

run() { ( cd / && bash "$INV/scripts/update-data.sh" "$@" 2>&1 < /dev/null ) | sed -E 's/^investments( |$)//'; }
limit_line() { printf '%s\n' "$1" | grep '^limit: '; }

# help
out="$(run -h)"; code=$?
is "-h: exit 0" "$code" 0
has "-h: -l is the limit, for tests, with its env var on the same line" "$out" '^  -l N, --limit N +for tests: .*\(env UPDATE_DATA_LIMIT\)$'
has "-h: -p with its env var on the same line" "$out" '^  -p N, --parallel N +.*\(env UPDATE_DATA_PARALLEL\)$'
has "-h: --list only long, with its env var" "$out" '^  --list +.*\(env UPDATE_DATA_LIST=1\)$'
has "-h: --no-push with its env var" "$out" '^  --no-push +.*\(env UPDATE_DATA_NO_PUSH=1\)$'
has "-h: --watch with its env var" "$out" '^  --watch +.*\(env UPDATE_DATA_WATCH=1\)$'
has "-h: --interval with its env var" "$out" '^  --interval=N +.*\(env UPDATE_DATA_INTERVAL=N\)$'
hasnot "-h: no -j or --jobs" "$out" '(^| )(-j|--jobs)([ ,N=]|$)'
is "--help is -h" "$(run --help)" "$out"

# --list prints the parsed limit and parallel; each flag form and its env var give the same output
base="$(run --list)"
is "--list: default limit and parallel" "$(limit_line "$base")" "limit: none, parallel: 3"
has "--list: Stocks first" "$(printf '%s\n' "$base" | head -1)" '^Stocks$'
want="$(run --list -l 3 -p 2)"
is "--list -l 3 -p 2" "$(limit_line "$want")" "limit: 3 per repo (for tests, nothing committed), parallel: 2"
is "-l3 -p2 == -l 3 -p 2" "$(run --list -l3 -p2)" "$want"
is "--limit 3 --parallel 2 == -l 3 -p 2" "$(run --list --limit 3 --parallel 2)" "$want"
is "--limit=3 --parallel=2 == -l 3 -p 2" "$(run --list --limit=3 --parallel=2)" "$want"
is "UPDATE_DATA_LIMIT=3 UPDATE_DATA_PARALLEL=2 == -l 3 -p 2" "$(UPDATE_DATA_LIMIT=3 UPDATE_DATA_PARALLEL=2 run --list)" "$want"
is "UPDATE_DATA_LIST=1 == --list" "$(UPDATE_DATA_LIST=1 run -l 3 -p 2)" "$want"
is "flag beats env: UPDATE_DATA_LIMIT=9 UPDATE_DATA_PARALLEL=8 -l 3 -p 2" "$(UPDATE_DATA_LIMIT=9 UPDATE_DATA_PARALLEL=8 run --list -l 3 -p 2)" "$want"
is "flag beats a wrong env: UPDATE_DATA_LIMIT=x -l 3 -p 2" "$(UPDATE_DATA_LIMIT=x run --list -l 3 -p 2)" "$want"
is "--list with names: limit line too" "$(limit_line "$(run --list -l 2 Plain,stocks)")" "limit: 2 per repo (for tests, nothing committed), parallel: 3"

# wrong values and removed flags exit 2
for args in "-j 2" "--jobs 2" "-j2" "--jobs=2"; do
  # shellcheck disable=SC2086
  out="$(run --list $args)"; code=$?
  is "$args: exit 2 (removed)" "$code" 2
  has "$args: unknown option" "$out" '^update-data.sh: unknown option: -'
done
out="$(run --list -l x)"; code=$?
is "-l x: exit 2" "$code" 2
is "-l x: the message" "$out" "update-data: -l needs a positive number, got 'x'"
out="$(run --list -l 0)"; code=$?
is "-l 0: exit 2" "$code" 2
out="$(run --list -l)"; code=$?
is "-l at the end: exit 2" "$code" 2
is "-l at the end: the message" "$out" "update-data: -l needs a positive number, got ''"
out="$(run --list -p x)"; code=$?
is "-p x: exit 2" "$code" 2
is "-p x: the message" "$out" "update-data: -p needs a positive number, got 'x'"
out="$(UPDATE_DATA_LIMIT=0 run --list)"; code=$?
is "UPDATE_DATA_LIMIT=0: exit 2" "$code" 2
is "UPDATE_DATA_LIMIT=0: the message names the variable" "$out" "update-data: UPDATE_DATA_LIMIT needs a positive number, got '0'"
out="$(UPDATE_DATA_PARALLEL=y run --list)"; code=$?
is "UPDATE_DATA_PARALLEL=y: exit 2" "$code" 2

# a limit run with the fake updaters: MAX_FETCHES reaches every repo, nothing is committed, pushed or published, every tree stays clean
before="$(for r in Shared Plain Stocks; do git -C "$TMP/remotes/$r.git" rev-parse main; done)"
out="$(run -l 2 -p 1)"; code=$?
is "limit run: exit 0" "$code" 0
has "limit run: Shared data discarded" "$out" '^OK      Shared: limit run: data discarded \('
has "limit run: Plain data discarded" "$out" '^OK      Plain: limit run: data discarded \('
has "limit run: Stocks local only" "$out" '^OK      Stocks: limit run: not published, local feed only \('
is "limit run: every updater got MAX_FETCHES=2" "$(grep -c '(run) MAX_FETCHES=2$' "$CALLS")" 3
has "limit run: Stocks restores its published feed first" "$(cat "$CALLS")" '^Stocks --restore-from --if-newer MAX_FETCHES=2$'
hasnot "limit run: Stocks is neither pruned nor published" "$(cat "$CALLS")" '^Stocks .*--(prune|publish)'
is "limit run: data-commit.ts never ran" "$([ -e "$CALLS.commit" ] && echo ran || echo no)" no
is "limit run: no remote moved" "$(for r in Shared Plain Stocks; do git -C "$TMP/remotes/$r.git" rev-parse main; done)" "$before"
is "limit run: no local commit" "$(for r in Shared Plain Stocks; do git -C "$INV/$r" rev-list --count origin/main..main; done | tr '\n' ' ')" "0 0 0 "
is "limit run: git status --short is clean in every repo" "$(for r in Shared Plain Stocks; do git -C "$INV/$r" status --short; done)" ""
is "limit run: the Stocks feed stays local (gitignored)" "$([ -s "$INV/Stocks/api/stocks/data.json" ] && echo yes || echo no)" yes
: > "$CALLS"
out="$(UPDATE_DATA_LIMIT=1 run -p 2 Shared Plain)"; code=$?
is "UPDATE_DATA_LIMIT=1, parallel: exit 0" "$code" 0
is "UPDATE_DATA_LIMIT=1, parallel: MAX_FETCHES=1 in both" "$(grep -c '(run) MAX_FETCHES=1$' "$CALLS")" 2
is "UPDATE_DATA_LIMIT=1, parallel: clean trees" "$(for r in Shared Plain; do git -C "$INV/$r" status --short; done)" ""

# --watch and --interval: wrong values exit 2
out="$(run --list --watch=5)"; code=$?
is "--watch=5: exit 2" "$code" 2
has "--watch=5: names --interval" "$out" '^update-data.sh: --watch takes no value'
out="$(run --list --interval=5)"; code=$?
is "--interval without --watch: exit 2" "$code" 2
for bad in --interval --interval= --interval=-1 --interval=x; do
  out="$(run --list --watch "$bad")"; code=$?
  is "$bad: exit 2" "$code" 2
  has "$bad: needs a number" "$out" '^update-data.sh: --interval=N needs a whole number of minutes'
done
out="$(UPDATE_DATA_WATCH=x run --list)"; code=$?
is "UPDATE_DATA_WATCH=x: exit 2" "$code" 2

# the loop never ends by itself: a fake sleep records the pause and returns at once; the loop runs in its own process
# group and is stopped as soon as its third run starts
mkdir -p "$TMP/bin"
printf '%s\n' '#!/bin/sh' 'echo "sleep $*" >> "$WATCH_SLEEPS"' > "$TMP/bin/sleep"; chmod +x "$TMP/bin/sleep"
export WATCH_SLEEPS="$TMP/sleeps"
watch_run() {
  local pid i
  : > "$WATCH_SLEEPS"; : > "$TMP/watch.log"
  set -m
  ( cd / && PATH="$TMP/bin:$PATH" exec bash "$INV/scripts/update-data.sh" "$@" > "$TMP/watch.log" 2>&1 < /dev/null ) &
  pid=$!
  set +m
  for ((i = 0; i < 300; i++)); do ! grep -q 'watch: run 3 starts' "$TMP/watch.log" || break; sleep 0.1; done
  kill -KILL -- "-$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  sed -E 's/^investments( |$)//' "$TMP/watch.log"
}
out="$(watch_run --list --watch)"
has "watch: the next run starts now" "$out" '^watch: run 1 ended with exit 0; next run starts now \(Ctrl-C stops\)$'
has "watch: a third run started" "$out" '^watch: run 3 starts at '
is "watch: no pause after a success" "$(cat "$WATCH_SLEEPS")" ""
out="$(watch_run --watch nosuchrepo)"
has "watch, failed run: says 30 s" "$out" '^watch: run 1 ended with exit 2; next run in 30 s \(Ctrl-C stops\)$'
is "watch, failed run: pauses 30 s" "$(head -1 "$WATCH_SLEEPS")" "sleep 30"
out="$(watch_run --list --watch --interval=5)"
has "watch --interval=5: names the time" "$out" '^watch: run 1 ended with exit 0; next run in 5 min at [0-9:]{8} \(Ctrl-C stops\)$'
is "watch --interval=5: pauses 5 minutes" "$(head -1 "$WATCH_SLEEPS")" "sleep 300"

# Ctrl-C during the pause: the signal reaches the whole group, the last line must still get out and the exit is 0
: > "$TMP/watch.log"
set -m
( cd / && exec bash "$INV/scripts/update-data.sh" --list --watch --interval=5 > "$TMP/watch.log" 2>&1 < /dev/null ) &
pid=$!
set +m
for ((i = 0; i < 300; i++)); do ! grep -q 'next run in 5 min' "$TMP/watch.log" || break; sleep 0.1; done
stopped_at=$SECONDS
kill -INT -- "-$pid" 2>/dev/null; wait "$pid" 2>/dev/null; code=$?
took=$((SECONDS - stopped_at))
is "Ctrl-C under --watch: exit 0" "$code" 0
is "Ctrl-C under --watch: does not wait for the end of the pause" "$((took < 30))" 1
has "Ctrl-C under --watch: says stopped" "$(sed -E 's/^investments( |$)//' "$TMP/watch.log")" '^watch: stopped$'

# Ctrl-C in the middle of a run, the updaters still busy
: > "$TMP/watch.log"; : > "$CALLS"
set -m
( cd / && FAKE_SLEEP=60000 exec bash "$INV/scripts/update-data.sh" --no-push --watch > "$TMP/watch.log" 2>&1 < /dev/null ) &
pid=$!
set +m
for ((i = 0; i < 600; i++)); do [ ! -s "$CALLS" ] || break; sleep 0.1; done
is "Ctrl-C mid run: an updater was running" "$([ -s "$CALLS" ] && echo yes)" yes
stopped_at=$SECONDS
kill -INT -- "-$pid" 2>/dev/null; wait "$pid" 2>/dev/null; code=$?
took=$((SECONDS - stopped_at))
kill -KILL -- "-$pid" 2>/dev/null
is "Ctrl-C mid run: exit 0" "$code" 0
is "Ctrl-C mid run: returns at once" "$((took < 30))" 1
has "Ctrl-C mid run: says stopped" "$(sed -E 's/^investments( |$)//' "$TMP/watch.log")" '^watch: stopped$'

# --tradingview: the workspace tool (a stand-in here) gets the log folder and the repos; no updater, no git; refused in CI
: > "$CALLS"
out="$(run --tradingview Plain)"; code=$?
is "--tradingview without the workspace tool: exit 2" "$code" 2
has "--tradingview without the workspace tool: the message" "$out" 'needs the workspace scripts/tradingview folder'
mkdir -p "$TMP/scripts/tradingview"
printf '%s\n' "import { appendFileSync } from 'node:fs';" \
  "appendFileSync(process.env.FAKE_CALLS!, 'tradingview ' + process.argv.slice(2).join(' ') + '\\n');" > "$TMP/scripts/tradingview/update.ts"
before="$(for r in Shared Plain Stocks; do git -C "$INV/$r" rev-parse HEAD; git -C "$INV/$r" status --short; done)"
out="$(run --tradingview Plain Stocks)"; code=$?
is "--tradingview: exit 0" "$code" 0
has "--tradingview: the tool gets the log folder and the repos" "$(cat "$CALLS")" '^tradingview --logs logs/update-data/[0-9_-]+ Plain Stocks$'
hasnot "--tradingview: no updater ran" "$(cat "$CALLS")" '\(run\)'
is "--tradingview: no repo changed" "$(for r in Shared Plain Stocks; do git -C "$INV/$r" rev-parse HEAD; git -C "$INV/$r" status --short; done)" "$before"
: > "$CALLS"
UPDATE_DATA_TRADINGVIEW=1 run Plain > /dev/null
has "UPDATE_DATA_TRADINGVIEW=1 == --tradingview" "$(cat "$CALLS")" '^tradingview --logs .* Plain$'
: > "$CALLS"; rm -rf "$INV/logs"
out="$(CI=1 run --tradingview Plain)"; code=$?
is "CI=1 --tradingview: exit 1" "$code" 1
is "CI=1 --tradingview: the tool did not run" "$(cat "$CALLS")" ""
is "CI=1 --tradingview: nothing written" "$([ -e "$INV/logs" ] && echo written || echo no)" no

# --publish: only with --tradingview; the round of the stand-in tool is written into the feed, committed and pushed
: > "$CALLS"; rm -rf "$INV/logs"
before="$(for r in Shared Plain Stocks; do git -C "$INV/$r" rev-parse HEAD; git -C "$INV/$r" status --short; done)"
out="$(run --publish Plain)"; code=$?
is "--publish without --tradingview: exit 2" "$code" 2
has "--publish without --tradingview: the message" "$out" 'publish works with --tradingview only'
out="$(run --tradingview --publish -l 1 Plain)"; code=$?
is "--publish with -l: exit 2" "$code" 2
out="$(run --tradingview --publish --no-push Plain)"; code=$?
is "--publish with --no-push: exit 2" "$code" 2
out="$(run --publish --watch Plain)"; code=$?
is "--publish --watch without --tradingview: stops at once, exit 2" "$code" 2
out="$(CI=1 run --tradingview --publish Plain)"; code=$?
is "CI=1 --tradingview --publish: exit 1" "$code" 1
is "a refused --publish: no tool, no updater" "$(cat "$CALLS")" ""
is "a refused --publish: no file" "$([ -e "$INV/logs" ] && echo written || echo no)" no
is "a refused --publish: no repo changed" "$(for r in Shared Plain Stocks; do git -C "$INV/$r" rev-parse HEAD; git -C "$INV/$r" status --short; done)" "$before"

repo Pub "          bun ./scripts/data-commit.ts api/pub" "$(updater api/pub)"
printf '%s\n' "import { execSync } from 'node:child_process';" \
  "const git = (c: string) => execSync('git ' + c, { cwd: __dirname + '/..' }).toString();" \
  "if (git('status --porcelain api/pub').trim()) { git('add api/pub'); git('commit -qm \"chore(data): update data\"'); git('push -q origin main'); console.log('committed'); }" \
  "else console.log('no data change');" > "$TMP/seed/Pub/scripts/data-commit.ts"
( cd "$TMP/seed/Pub" && mkdir -p api/pub && printf '%s\n' '{"generatedAt":"2026-01-01T00:00:00Z","funds":[{"ticker":"AAA","asOfDate":"2026-01-01","navValue":1},{"ticker":"BBB","asOfDate":"2026-01-01","navValue":1}]}' > api/pub/index.json \
  && bun install --silent >/dev/null 2>&1; git add -A && git commit -q -m "chore(data): feed" && git push -q origin main ) || { echo "fixture failed: Pub"; exit 2; }
git -C "$INV/Pub" pull -q
cp "$(dirname "$SH")/tradingview-overlay.ts" "$INV/scripts/"
printf '%s\n' "import { mkdirSync, writeFileSync } from 'node:fs';" \
  "const dir = __dirname + '/../../investments/.tradingview/Pub';" "mkdirSync(dir, { recursive: true });" "const at = new Date().toISOString();" \
  "writeFileSync(dir + '/AAA.json', JSON.stringify({ schemaVersion: 1, repo: 'Pub', ticker: 'AAA', updated: at, tvSymbol: 'AMEX:AAA', groups: { nav: { source: 'tradingview', asOf: '2026-01-02', row: { navValue: 2, asOfDate: '2026-01-02' } } } }));" \
  "writeFileSync(dir + '/_round.json', JSON.stringify({ updated: at, tickers: ['AAA'] }));" > "$TMP/scripts/tradingview/update.ts"
commits() { git -C "$TMP/remotes/Pub.git" rev-list --count main; }
n="$(commits)"
out="$(run --tradingview --publish Pub)"; code=$?
is "--publish: exit 0" "$code" 0
has "--publish: one line names the ticker, the group and the commit" "$out" '^Pub +published  AAA \(nav\); unchanged 0; commit [0-9a-f]+$'
is "--publish: one commit pushed" "$(( $(commits) - n ))" 1
has "--publish: the other row is as it was" "$(git -C "$TMP/remotes/Pub.git" show main:api/pub/index.json)" '"ticker":"BBB","asOfDate":"2026-01-01","navValue":1\}'
has "--publish: the stamp of the ticker" "$(git -C "$TMP/remotes/Pub.git" show main:api/pub/tradingview.json)" '"AAA": "20'
n="$(commits)"
out="$(run --tradingview --publish Pub)"; code=$?
is "a second --publish: exit 0" "$code" 0
has "a second --publish: nothing committed" "$out" '^Pub +unchanged  no data change; unchanged 1; nothing committed$'
is "a second --publish: no commit" "$(( $(commits) - n ))" 0

echo "$N checks, $FAILS failed"
[ "$FAILS" -eq 0 ]
