# Data and local server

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

## Layout after install

`./scripts/install.sh` clones the repos into subfolders (ignored by `.gitignore`); every one stays an independent git repo

```
investments/          this repo: the shell (src/) and the scripts (scripts/)
  ETFs/               the ETFs hub repo
  Stocks/             the Stocks repo (its data: Stocks/api/stocks)
  AAM/ ... iShares/   the 29 ETF brand repos (their data: <Brand>/api/<slug>)
  compounders-scores/ a data repo: the compounder scores read by the apps (its data: compounders-scores/api)
```

`install.sh` also clones the data repos listed in `package.json` `dataDeps.reads` (today `compounders-scores`). `bun run serve` serves its `api/` at `/compounders-scores/api/`; without the clone the apps read `https://daggerok.github.io/compounders-scores/api/index.json`. `PORT=4000 bun run serve` changes the port
