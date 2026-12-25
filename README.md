# Investments

ETFs and Stocks in one app, one tab per tool, live at <https://daggerok.github.io/investments/>. Each tab is the real, unchanged app of its own repository shown in a frame, so it keeps all of its functionality, URL parameters and saved state. On GitHub Pages the tabs show the apps' own Pages sites

<!-- toc -->
<a id="toc"></a>

**Оглавление**

- [How to use](#how-to-use)
- [Features](#features)
- [Возможности](#vozmozhnosti)
- [Quick start](#quick-start)
- [License](#license)
<!-- /toc -->

<a id="how-to-use"></a>
## How to use

- Pick a tab: ETFs or Stocks. Opened tabs stay loaded, so switching loses nothing
- The shown tab is in the URL (`#etfs`, `#stocks`) and remembered in the browser
- The theme button inside an app cycles Light, Dark and Auto (Auto follows the system setting); the other app and this page follow it
- `Open in a new tab` opens the shown app on its own

[к оглавлению](#toc)

<a id="features"></a>
## Features

**Shell**
- One tab per app, ETFs and Stocks, each in its own frame
- Opened tabs stay loaded, nothing is lost on switching
- The shown tab is kept in the URL and in the browser
- One theme for both apps: Light, Dark or Auto, saved per app and kept equal
- Open the shown app in a new tab
- `?api=remote` and `?api=local` choose where the apps read data, passed on to both apps

**Stocks** - full list in [Stocks features](https://github.com/daggerok/Stocks#features)
- Screener of Nasdaq, NYSE and Cboe stocks with SEC fundamentals
- Presets, five scores, peers and a ticker page with statements and DCF
- Guide to every metric in English and Russian

**ETFs** - full list in [ETFs features](https://github.com/daggerok/ETFs#features)
- Every ETF of 29 brands in one sortable table
- Cross-brand Watchlist with aggregated holdings
- Per-fund Overview, Holdings, History and Distributions

**Scripts**
- `install.sh` clones the ETFs hub, Stocks and the 29 brands, and installs bun when missing
- `update.sh` fast-forwards `main` of every cloned repo
- `update-data.sh` refreshes the data of Stocks and the brands, commits and pushes it, with a log per run; every line starts with the repo column and the progress lines keep aligned columns (repo, `n/N`, ticker, status, details); `-l N` is a test run (at most N funds or stocks per repo, nothing committed or published, the data discarded), `-p N` repos at once, `--list` only lists; each flag has an env var (`UPDATE_DATA_LIMIT`, `UPDATE_DATA_PARALLEL`, `UPDATE_DATA_LIST=1`, `UPDATE_DATA_NO_PUSH=1`); `--watch` runs again after each run until Ctrl-C and `--interval=N` sets N minutes between runs (default 0, 30 s after a failed run; env `UPDATE_DATA_WATCH=1`, `UPDATE_DATA_INTERVAL=N`)
- `update-data.sh --tradingview` (local only, needs the private workspace scripts and your TradingView session) loads prices, NAV, AUM and dividend figures of the ETF brands, and prices, market cap based valuation and dividend figures of Stocks, into the gitignored `.tradingview/`; for ETF funds also the whole holdings list (when TradingView has all of it and it is dated later than the published one) and new days of a price history; the local app shows them over the published data wherever they are as fresh or fresher (`TRADINGVIEW_OVERLAY=0` turns it off); nothing is committed or published
- `update-data.sh --tradingview --publish` (only with the flag, never on its own) then writes the tickers that round checked into the data of their repos and publishes them: a commit and push per ETF brand, a `gh-pages` publish for Stocks. Name them with `TICKERS="SCHD AAPL"`; every other ticker keeps its published files, a run with nothing new commits nothing, and for 60 minutes the data runs on GitHub leave the published tickers alone (`api/<feed>/tradingview.json`). Not with `-l` or `--no-push`
- A repo with local commits that are not `chore(data):`, or one another run is updating, is skipped and reported by `update-data.sh`; Ctrl-C or `kill <pid>` stops the whole run
- `clean.sh` removes cloned repos, never one with unsaved work or a linked git worktree
- `sec-ua.sh` copies the SEC contact into the secret of every repo that needs it
- `build-apps.sh` builds the apps for the local server
- Every script runs from any folder and has `--help`; `install.sh`, `update.sh`, `update-data.sh` and `clean.sh` also take `-p N` for parallel work

**Local server**
- `bun run serve` builds and serves the shell and both apps with the cloned data on <http://localhost:1234>
- `bun run dev` rebuilds on every change with `parcel watch`
- The data is never copied: every app reads the repo it belongs to

[к оглавлению](#toc)

<a id="vozmozhnosti"></a>
## Возможности

**Оболочка**
- Одна вкладка на приложение, ETFs и Stocks, каждое в своем фрейме
- Открытые вкладки остаются загруженными, при переключении ничего не теряется
- Показанная вкладка хранится в адресе и в браузере
- Одна тема для обоих приложений: Light, Dark или Auto, сохраняется для каждого приложения и держится одинаковой
- Открыть показанное приложение в новой вкладке
- `?api=remote` и `?api=local` выбирают, откуда приложения читают данные, параметр передается обоим

**Stocks** - полный список в [возможностях Stocks](https://github.com/daggerok/Stocks#возможности)
- Скринер акций Nasdaq, NYSE и Cboe с фундаменталом из SEC
- Пресеты, пять оценок, аналоги и страница тикера с отчетностью и DCF
- Справочник по каждой метрике на английском и русском

**ETFs** - полный список в [возможностях ETFs](https://github.com/daggerok/ETFs#возможности)
- Все ETF 29 брендов в одной сортируемой таблице
- Общий Watchlist с суммарными позициями
- Обзор, позиции, история и выплаты по каждому фонду

**Скрипты**
- `install.sh` клонирует хаб ETFs, Stocks и 29 брендов и ставит bun, если его нет
- `update.sh` подтягивает `main` каждого клонированного репозитория
- `update-data.sh` обновляет данные Stocks и брендов, коммитит и пушит их, с логом на каждый запуск; каждая строка начинается с колонки репо, строки прогресса идут ровными колонками (репо, `n/N`, тикер, статус, подробности); `-l N` - тестовый запуск (не больше N фондов или акций на репо, ничего не коммитится и не публикуется, данные удаляются), `-p N` - репо одновременно, `--list` - только список; у каждого флага есть переменная окружения (`UPDATE_DATA_LIMIT`, `UPDATE_DATA_PARALLEL`, `UPDATE_DATA_LIST=1`, `UPDATE_DATA_NO_PUSH=1`); `--watch` повторяет запуск до Ctrl-C, а `--interval=N` задаёт паузу в N минут между запусками (по умолчанию 0, после неудачного 30 с; env `UPDATE_DATA_WATCH=1`, `UPDATE_DATA_INTERVAL=N`)
- `update-data.sh --tradingview` (только локально, нужны скрипты приватного workspace и ваша сессия TradingView) загружает цены, NAV, AUM и дивидендные показатели брендов ETF, а также цены, оценки по капитализации и дивидендные показатели Stocks в игнорируемую git папку `.tradingview/`; для фондов ETF ещё весь список holdings (когда TradingView отдаёт его целиком и он датирован позже опубликованного) и новые дни истории цен; локальное приложение показывает их поверх опубликованных данных там, где они не старее (`TRADINGVIEW_OVERLAY=0` выключает это); ничего не коммитится и не публикуется
- `update-data.sh --tradingview --publish` (только с этим флагом, сам по себе никогда) после раунда записывает проверенные в нём тикеры в данные их репозиториев и публикует: коммит и push на каждый бренд ETF, публикация `gh-pages` для Stocks. Назовите их через `TICKERS="SCHD AAPL"`; файлы остальных тикеров не меняются, запуск без новых данных ничего не коммитит, и 60 минут запуски на GitHub не трогают опубликованные тикеры (`api/<feed>/tradingview.json`). Не работает с `-l` и `--no-push`
- Репозиторий с локальными коммитами не `chore(data):` или тот, который обновляет другой запуск, `update-data.sh` пропускает и сообщает об этом; Ctrl-C или `kill <pid>` останавливает весь запуск
- `clean.sh` удаляет клонированные репозитории, но не тот, где есть несохраненная работа или связанный git worktree
- `sec-ua.sh` копирует контакт для SEC в секрет каждого нужного репозитория
- `build-apps.sh` собирает приложения для локального сервера
- Каждый скрипт работает из любой папки и имеет `--help`; `install.sh`, `update.sh`, `update-data.sh` и `clean.sh` ещё принимают `-p N` для параллельной работы

**Локальный сервер**
- `bun run serve` собирает и запускает оболочку и оба приложения с клонированными данными на <http://localhost:1234>
- `bun run dev` пересобирает при каждом изменении через `parcel watch`
- Данные не копируются: каждое приложение читает репозиторий, которому они принадлежат

[к оглавлению](#toc)

<a id="quick-start"></a>
## Quick start

```bash
git clone https://github.com/daggerok/investments && cd investments
./scripts/install.sh --depth 1   # clones ETFs, Stocks and the 29 brands
bun run serve                    # http://localhost:1234
bun test
bun run build-github-pages
```

The shell is built by Parcel: `src/index.html`, `src/index.css` (Tailwind CSS v4) and `src/main.ts`. Each app is verified in its own repository

- Data lives only in its own repo and is never copied (update once with `./scripts/update-data.sh iShares` or the repo's workflow); `install.sh` also clones the data repos from `package.json` `dataDeps.reads`
- The local server maps each app and its `api/` to the cloned folders; what is not cloned falls back to GitHub Pages
- `PORT=4000 bun run serve` changes the port; `?api=remote` makes both apps read GitHub Pages, `?api=local` keeps them strictly local

[к оглавлению](#toc)

<a id="license"></a>
## License

[MIT](./LICENSE)

Independent, unofficial tool, not affiliated with any ETF issuer or listed company. It combines the public feeds of the daggerok repositories, built from issuers' public pages, SEC EDGAR filings and Yahoo Finance. Nothing here is investment advice

[к оглавлению](#toc)
