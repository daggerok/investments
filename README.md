# Investments

All investment tools in one app, one tab per tool:

- **ETFs** - the [ETFs hub](https://github.com/daggerok/ETFs): every ETF of the 29 brand repositories in one sortable table, cross-brand Watchlist with aggregated holdings, per-fund Overview, Holdings, History and Distributions tabs
- **Stocks** - the [Stocks](https://github.com/daggerok/Stocks) screener: Nasdaq, NYSE and Cboe stocks only (ETFs are screened in the ETFs tab); SEC fundamentals with quarters and TTM (ADR and IFRS converted to USD), presets with an editor and a funnel, five scores with archetypes, statuses and flags, peers and similar to X, a ticker page with statements and DCF, weekly signals, a guide to every metric in English and Russian

Each tab is the real, unchanged application of its own repository shown in a frame, so it keeps all of its functionality, URL parameters and saved state. Opened tabs stay loaded, so switching between them loses nothing. The theme is shared: the button inside an app cycles Light, Dark and Auto (an A on the icon, Auto follows the system setting live), and the other app and this page follow it. The mode is saved per app and the page keeps them equal. The shown tab is in the URL (`#etfs`, `#stocks`) and remembered in the browser. `Open in a new tab` opens the shown app on its own

The application is published at <https://daggerok.github.io/investments/>. There the tabs show the apps' own GitHub Pages sites, so the shell is the only thing this repository deploys (`.github/workflows/github-pages.yml`)

## Using Bun

```bash
git clone https://github.com/daggerok/investments && cd investments
./scripts/install.sh --depth 1
bun run serve
```

`./scripts/install.sh` clones the ETFs hub, Stocks and the 29 ETF brand repositories into subfolders of this one (they are ignored by `.gitignore`), so the whole layout is:

```
investments/          this repo: the shell (src/) and the scripts (scripts/)
  ETFs/               the ETFs hub repo
  Stocks/             the Stocks repo (its data: Stocks/api/stocks)
  AAM/ ... iShares/   the 29 ETF brand repos (their data: <Brand>/api/<slug>)
  compounders-scores/ a data repo (pattern data-repo): the compounder scores, read by the apps (its data: compounders-scores/api)
```

`install.sh` also clones the data repos that `package.json` lists in `dataDeps.reads` (today `compounders-scores`), in a folder named as the repo; to clone one by hand run `git clone git@github.com:daggerok/compounders-scores.git compounders-scores` in this folder. `bun run serve` serves its `api/` at `/compounders-scores/api/`; without the clone the apps read `https://daggerok.github.io/compounders-scores/api/index.json` from GitHub Pages

`bun run serve` builds the shell (`bun run build`), builds ETFs and Stocks inside their own folders with their own `build-github-pages` script (`bun run build-apps`, packages are installed first when missing) and starts `scripts/serve.ts` on <http://localhost:1234> (`PORT=4000 bun run serve` to change it). `bun run dev` serves the same way and rebuilds the shell, ETFs and Stocks with `parcel watch` on every change: reload the page to see it. Ctrl+C stops the watchers too

### Data: one copy, used everywhere

The data lives only in the repository it belongs to and is never copied. Update a brand once (here with `./scripts/update-data.sh iShares`, in the ETFs hub, in the brand repository itself or by its scheduled workflow) and the same `api/` is what the brand app, the ETFs hub and this app read. Same for Stocks

The local server maps every app to the cloned folders:

| Request | Served from |
| --- | --- |
| `/` | `dist/` (the shell) |
| `/ETFs/<Brand>/api/**` | `<Brand>/api/**`: the hub reads `./<Brand>/api/<slug>/` next to its page, exactly as in the ETFs repo layout |
| `/ETFs/**` | `ETFs/dist/**` |
| `/Stocks/api/**` | `Stocks/api/**`, always the current feed |
| `/Stocks/**` | `Stocks/dist/**` |
| `/compounders-scores/api/**` | `compounders-scores/api/**`: the clone of a data repo (pattern data-repo) listed in `package.json` `dataDeps.reads`; only its `api/` is served |

A brand or Stocks feed that is not cloned is a 404, which the apps already answer by reading that feed from GitHub Pages (the hub marks such a brand `remote`). An app that is not cloned or not built is redirected to its GitHub Pages site. `?api=remote` (`http://localhost:1234/?api=remote`) makes both apps read GitHub Pages and `?api=local` keeps them strictly local: the parameter is passed on to the apps

### Scripts

All scripts resolve this folder from their own location, so they work from any working directory. Every cloned repository stays an independent git repository, so you can develop, commit and open pull requests in any of them separately

- `./scripts/install.sh` checks that git is installed, installs bun with the official script when missing, runs `bun i -E` here and clones the repositories. No arguments clones all 31; repositories can be listed separated by spaces and/or commas, case-insensitive (`./scripts/install.sh Stocks VanEck,Tema`). `-d 1` / `--depth 1` is the fastest and smallest way to just run the app, `-s` / `--ssh` clones over SSH, `-p N` / `--parallel N` sets the parallel clones (default 3). Already cloned repositories are skipped
- `./scripts/update.sh` fetches (with prune and tags) and fast-forwards `main` (or `master`) of every cloned repository, so you get the data others pushed. It switches every repository to that branch first, so commit or stash work in progress before running it. Same arguments (`./scripts/update.sh ETFs Stocks`, `-p N`, 3 in parallel by default); `-l` / `--list` only prints the repositories that would be updated; the run ends with a list of the failed ones and how long it took
- `./scripts/update-data.sh` refreshes the data of Stocks and the brands, up to 3 at a time (`-p N`, Stocks included: it starts first as the longest run, then the brands in name order), with each repository's own updater, then commits and pushes it the way its `update-data.yml` workflow does: pull `main` fast-forward, `bun install --frozen-lockfile`, `./scripts/update-data.ts`, `git add api/<feed>`, commit, push (when `main` moved meanwhile it rebases the data commit and retries). The feed folder and the commit message are read from the repository's workflow; the ETFs hub has no data and is not listed. Stocks keeps its feed out of git: the script updates `Stocks/api/stocks` locally like its workflow: it first takes the published feed with `./scripts/update-data.ts --restore-from --if-newer` when that is newer than the local one (a scheduled run on GitHub) or the local one is empty, updates with `--signals`, removes the folders of delisted stocks with `./scripts/update-data.ts --prune`, then publishes with `./scripts/update-data.ts --publish` and commits nothing (`--no-push` skips the publish). A repository that is not on `main` or has uncommitted changes outside its feed folder is skipped and reported, never touched; uncommitted changes inside the feed folder only are the leftover of an interrupted run and are discarded before the pull, since the updater regenerates them. `--no-push` commits without pushing, `-l` / `--list` only prints the repositories in the order they would start; update controls are environment variables passed to every updater (`REQUEST_SLEEP=1 ./scripts/update-data.sh VanEck`, `TICKERS=AAPL ./scripts/update-data.sh Stocks`). A summary lists every repository at the end, a failed one with its reason (not on `main`, uncommitted changes, a failed pull, push or `update-data.ts` exit code), every repository and the whole run show when they started and finished and how long they took (`OK      SPDR: committed 1a2b3c4, pushed (10:02:11 -> 10:21:09, 18m58s)`), and the exit code is non-zero if any failed. Every run is saved in `logs/update-data/<date>_<time>/` (gitignored, the last 30 runs are kept): `<repo>.log` with the whole output of each repository and `summary.log`; the summary line of a failed repository names its log. `-p N` (`--parallel N`, `-j N`, `--jobs N`, default 3) updates up to N repositories at the same time and every output line then starts with `[<repo>]`; `-p 1` goes one after another in plain sections; keep N at 3-4, the repositories share the SEC and Yahoo rate limits of your IP. The `update-data.yml` workflows of Stocks and the brands also run on GitHub every workday at 9:37 and 20:17 New York time; a local run does not conflict with them (a rejected push rebases and retries, Stocks starts from the newer published feed). The same script is `ETFs/scripts/update-data.sh` in the ETFs hub. Useful where a provider blocks GitHub's runners, since the data comes from your own connection. The SEC contact (`SEC_UA`: your name and email, which SEC EDGAR asks of automated tools) is never kept in a repository: every updater takes the environment variable `SEC_UA`, else the one line of `~/.config/daggerok/sec-ua`. The first run in a terminal without both asks for it once and saves it there (mode 600, never printed); without a terminal it prints one warning, Stocks then fails and the brands skip their SEC EDGAR fallback.
- `./scripts/clean.sh` removes cloned repositories again (all, or the listed ones). A repository with uncommitted changes, untracked or ignored files other than build and tooling junk (`node_modules/`, `dist/`, `.parcel-cache/`, `.idea/`, `.venv/` and similar), unpushed commits, a detached-HEAD commit or stash entries is never removed, and neither is one on which git itself fails: it is kept with its path, the reason and the git command that shows it, so no work is lost. Repositories nested inside one (the brands in the ETFs hub clone) are checked with the same rules. `-n` / `--dry-run` only reports what would be removed and kept. Every script takes `-p N` in the same forms (`--parallel N`, `-j N`, `--jobs N`, `-pN`, `--parallel=N`) and has `--help`
- `./scripts/sec-ua.sh [repo ...]` copies the SEC contact of `~/.config/daggerok/sec-ua` into the repository secret `SEC_UA` of every cloned repository here that has `.github/workflows/update-data.yml` (Stocks and the brands; their scheduled workflows need it), or only the repositories named. The value goes to `gh secret set` through stdin and is never printed, only the repository names are; run it again after you change the file. Needs `gh` signed in
- `./scripts/build-apps.sh [ETFs] [Stocks]` builds the apps for the local server (called by `bun run serve`), `-h` prints the usage

Every script prints its usage with `-h` / `--help`

## TypeScript and verification

The shell is built by Parcel: `src/index.html` carries the markup, `src/index.css` the Tailwind CSS v4 styles and `src/main.ts` the tab logic. There is no `tsconfig.json`; Bun runs TypeScript out of the box

```bash
bun test                       # scripts/investments.test.ts: shell markup, script repo lists, server routing
bun run build-github-pages     # the published shell
```

Each app is verified in its own repository

## License

[MIT](./LICENSE)

Investments is an independent, unofficial tool; it is not affiliated with, endorsed by, or sponsored by any ETF issuer or listed company. It only combines the public static feeds of the daggerok repositories, which are generated from the issuers' public pages and downloads, public SEC EDGAR filings and Yahoo Finance. Fund names, tickers and brand names are trademarks of their respective owners. Nothing here is investment advice
