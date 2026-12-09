#!/usr/bin/env bash
# Copy the SEC contact into the repository secret SEC_UA of the repos cloned here (owner 2026-12-09). The contact is the one
# line of ~/.config/daggerok/sec-ua (outside every repo; the first ./scripts/update-data.sh in a terminal asks for it and
# saves it there). Every repo folder here with .github/workflows/update-data.yml gets it (Stocks and the ETF brands), or
# only the repos named. The value goes to `gh secret set` through stdin, never on a command line, and is never printed:
# only repo names are. Needs gh signed in with access to the repos. Run it again after you change the file.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

FILE="$HOME/.config/daggerok/sec-ua"

usage() {
  cat <<USAGE
Usage: ./scripts/sec-ua.sh [repo ...]

  (no arguments)  set the repository secret SEC_UA of every cloned repo here that has .github/workflows/update-data.yml
  repo ...        only these repos (folder names here, for example Stocks AAM)
  -h, --help      this text

The value is the one line of $FILE (your name and email for SEC EDGAR); it is sent to gh through stdin and never printed
USAGE
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac

if [ ! -s "$FILE" ]; then
  echo "$FILE is missing or empty: run ./scripts/update-data.sh once in a terminal (it asks for the contact) or write '<your name> <your email>' into it"
  exit 1
fi
if [ "$(tr -d '\r' < "$FILE" | grep -c .)" != 1 ]; then
  echo "$FILE must hold exactly one line: your name and email"
  exit 1
fi
command -v gh >/dev/null 2>&1 || { echo "gh is not installed (https://cli.github.com)"; exit 1; }

REPOS=()
if [ $# -gt 0 ]; then
  REPOS=("$@")
else
  for d in */; do
    d="${d%/}"
    [ -f "$d/.github/workflows/update-data.yml" ] && REPOS+=("$d")
  done
fi
[ ${#REPOS[@]} -gt 0 ] || { echo "no cloned repo with .github/workflows/update-data.yml here: run ./scripts/install.sh first"; exit 1; }

FAILED=0
for r in "${REPOS[@]}"; do
  if [ ! -f "$r/.github/workflows/update-data.yml" ]; then
    echo "SKIP    $r: no $r/.github/workflows/update-data.yml"; FAILED=1; continue
  fi
  slug="$(git -C "$r" remote get-url origin 2>/dev/null | sed -E 's#^(ssh://)?git@github\.com[:/]##; s#^https://github\.com/##; s#\.git$##')"
  case "$slug" in */*) ;; *) echo "FAILED  $r: no GitHub origin remote"; FAILED=1; continue ;; esac
  # one line without CR or LF, through stdin only
  if tr -d '\r\n' < "$FILE" | gh secret set SEC_UA -R "$slug" >/dev/null 2>&1; then
    echo "OK      $r ($slug)"
  else
    echo "FAILED  $r ($slug): gh secret set SEC_UA failed (gh auth status, repo access)"; FAILED=1
  fi
done
exit $FAILED
