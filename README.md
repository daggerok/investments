# Investments

ETFs and Stocks in one app, one tab per tool, live at https://daggerok.github.io/investments/ - each tab is the real, unchanged app of its own repository shown in a frame, so it keeps all of its functionality, URL parameters and saved state. On GitHub Pages the tabs show the apps' own Pages sites

<a id="toc"></a>

- [Contents](#english)
  - [How to use](#how-to-use)
  - [Features](#features)
  - [Getting started](#getting-started)
  - [Updating the data](#updating-the-data)
    - [Values from TradingView](#tradingview)
  - [License](#license)
- [Оглавление](#russian)
  - [Как пользоваться](#kak-polzovatsya)
  - [Возможности](#vozmozhnosti)
  - [Запуск для разработки](#zapusk)
  - [Обновление данных](#obnovlenie-dannyh)
    - [Значения из TradingView](#tradingview-ru)
  - [Лицензия](#licenziya)

---

<a id="english"></a>

<a id="how-to-use"></a>
## How to use

1. Open https://daggerok.github.io/investments/
2. Pick a tab, ETFs or Stocks. An opened tab stays loaded, so switching loses nothing
3. Work in the app as on its own site: its Guide button explains every column
4. Press the theme button inside an app to cycle Light, Dark and Auto (Auto follows the system setting): the other app and this page follow it
5. Press `Open in a new tab` to open the shown app on its own
6. Bookmark the address to come back to the same tab: `#etfs` or `#stocks`, and `#stocks/ticker=AAPL` opens the page of one stock

[back to contents](#toc)

<a id="features"></a>
## Features

**Shell**
- One tab per app, ETFs and Stocks, each in its own frame
- Opened tabs stay loaded, nothing is lost on switching
- The left and right arrow keys switch the tabs when a tab has the focus
- The shown tab is kept in the URL and in the browser
- What follows a slash in the URL is handed to the app: `#stocks/ticker=AAPL` opens the ticker page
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
- `install.sh` clones the ETFs hub, Stocks, the 29 brands and the data repos the app reads, and installs bun when missing
- `update.sh` fast-forwards `main` of every cloned repo and explains each failure with the commands to fix it
- `update-data.sh` refreshes the data of Stocks and the brands, commits and publishes it, see [Updating the data](#updating-the-data)
- `update-data.sh --tradingview` loads fresher values from your TradingView session for the local app, `--publish` also publishes them, see [Values from TradingView](#tradingview)
- `clean.sh` removes cloned repos, never one with unsaved work or a linked git worktree; `-n` only shows what would go
- `sec-ua.sh` copies the SEC contact into the secret of every cloned repo with a data workflow
- `build-apps.sh` builds the apps for the local server
- Every script runs from any folder and has `--help`; `install.sh`, `update.sh`, `update-data.sh` and `clean.sh` also take `-p N` for parallel work

**Local server**
- `bun run serve` builds and serves the shell and both apps with the cloned data on http://localhost:1234
- `bun run dev` rebuilds on every change with `parcel watch`
- The data is never copied: every app reads the repo it belongs to
- An app that is not cloned opens from GitHub Pages

[back to contents](#toc)

<a id="getting-started"></a>
## Getting started

```bash
git clone https://github.com/daggerok/investments && cd investments
./scripts/install.sh --depth 1   # clones ETFs, Stocks, the 29 brands and the data repos
bun run serve                    # http://localhost:1234
bun test
bun run build-github-pages       # the production build into dist/
```

- Stack: Bun, Parcel, Tailwind CSS 4 and plain TypeScript: `src/index.html`, `src/index.css`, `src/main.ts`, `src/route.ts` and `src/theme.ts`. Each app is verified in its own repository
- Data lives only in its own repo; the data repos to clone are listed in `package.json` `dataDeps.reads`
- `PORT=4000 bun run serve` changes the port; `?api=remote` makes both apps read GitHub Pages, `?api=local` keeps them strictly local
- Deploy: a push to `main` builds the shell and publishes it to GitHub Pages

[back to contents](#toc)

<a id="updating-the-data"></a>
## Updating the data

```bash
./scripts/update-data.sh                 # everything that is cloned, Stocks first
./scripts/update-data.sh iShares,Schwab  # only these repos
./scripts/update-data.sh -l 3 Stocks,AAM # a test on 3 funds or stocks per repo
```

- A brand gets a commit and a push of its `api/<feed>`, Stocks a publish of its site to `gh-pages`, the same as their GitHub workflows do
- `-p N` is the number of repos at once (3 by default), `--list` only prints the repos, `--no-push` keeps the new data on your machine
- `-l N` is a test run: at most N funds or stocks per repo, nothing is committed or published, the data of a brand is discarded and the data of Stocks stays local
- `--watch` runs again after each run until Ctrl-C, `--interval=N` sets N minutes between runs (0 by default, 30 seconds after a failed run)
- Each flag has an environment variable: `UPDATE_DATA_PARALLEL`, `UPDATE_DATA_LIST=1`, `UPDATE_DATA_NO_PUSH=1`, `UPDATE_DATA_LIMIT`, `UPDATE_DATA_WATCH=1`, `UPDATE_DATA_INTERVAL`, `UPDATE_DATA_TRADINGVIEW=1`, `UPDATE_DATA_PUBLISH=1`
- Every run is saved in `logs/update-data/<date>_<time>/`, a log per repo and a summary, the last 30 runs are kept; every line starts with the repo, then the progress `n/N`, the ticker, the status and the details in even columns
- A repo that is not on `main`, has uncommitted changes outside its data or local commits that are not `chore(data):`, or is being updated by another run is skipped and reported
- Ctrl-C or `kill <pid>` stops the whole run

<a id="tradingview"></a>
### Values from TradingView

```bash
./scripts/update-data.sh --tradingview                              # only for the local app
TICKERS="SCHD AAPL" ./scripts/update-data.sh --tradingview --publish # publish these two
```

- It works only on your machine, never in CI, and needs the private workspace scripts next to this repo and your TradingView session
- For an ETF it loads the price, NAV, AUM and dividend figures, new days of the price history, and the holdings list when TradingView has all of it and it is dated later than the published one
- For a stock it loads the price, the valuation based on market cap and the dividend figures
- Without `--publish` the values stay in the gitignored `.tradingview/` and nothing is committed or published: `bun run serve` shows them over the published data wherever they are as fresh or fresher, `TRADINGVIEW_OVERLAY=0` turns that off
- With `--publish` the tickers checked in this round are also written into the data of their repos and published: a commit and a push per brand, a `gh-pages` publish for Stocks. Other tickers keep their published files, a run with nothing new commits nothing
- `TICKERS` names the tickers, without it the round covers all of them; `--publish` does not go with `-l` or `--no-push`
- For 60 minutes the data runs on GitHub leave a published ticker alone, its time is kept in `api/<feed>/tradingview.json`. After that the next run updates it from its own sources again, so a value from TradingView can be replaced; a normal `update-data.sh` on your machine does not wait for the 60 minutes

[back to contents](#toc)

<a id="license"></a>
## License

MIT, see [LICENSE](LICENSE)

Independent, unofficial tool, not affiliated with any ETF issuer or listed company. It combines the public feeds of the daggerok repositories, built from issuers' public pages, SEC EDGAR filings and Yahoo Finance, for some tickers also from TradingView. Nothing here is investment advice

[back to contents](#toc)

---

<a id="russian"></a>

ETFs и Stocks в одном приложении, по вкладке на инструмент, открыто на https://daggerok.github.io/investments/ - каждая вкладка это настоящее приложение из своего репозитория, без изменений показанное во фрейме, поэтому все его функции, параметры адреса и сохраненное состояние работают как обычно. На GitHub Pages вкладки показывают собственные сайты приложений

<a id="kak-polzovatsya"></a>
## Как пользоваться

1. Открой https://daggerok.github.io/investments/
2. Выбери вкладку, ETFs или Stocks. Открытая вкладка остается загруженной, при переключении ничего не теряется
3. Работай в приложении как на его собственном сайте: кнопка Guide объясняет каждую колонку
4. Кнопка темы внутри приложения переключает Light, Dark и Auto (Auto следует за системой): второе приложение и эта страница меняются вместе с ним
5. Нажми `Open in a new tab`, чтобы открыть показанное приложение отдельно
6. Сохрани адрес в закладки, чтобы вернуться на ту же вкладку: `#etfs` или `#stocks`, а `#stocks/ticker=AAPL` открывает страницу одной акции

[к оглавлению](#toc)

<a id="vozmozhnosti"></a>
## Возможности

**Оболочка**
- Одна вкладка на приложение, ETFs и Stocks, каждое в своем фрейме
- Открытые вкладки остаются загруженными, при переключении ничего не теряется
- Стрелки влево и вправо переключают вкладки, когда фокус на вкладке
- Показанная вкладка хранится в адресе и в браузере
- Все, что стоит в адресе после косой черты, получает приложение: `#stocks/ticker=AAPL` открывает страницу акции
- Одна тема для обоих приложений: Light, Dark или Auto, сохраняется для каждого приложения и держится одинаковой
- Показанное приложение открывается в новой вкладке браузера
- `?api=remote` и `?api=local` выбирают, откуда приложения читают данные, параметр передается обоим

**Stocks** - полный список в [возможностях Stocks](https://github.com/daggerok/Stocks#vozmozhnosti)
- Скринер акций Nasdaq, NYSE и Cboe с фундаментальными данными из SEC
- Пресеты, пять оценок, аналоги и страница акции с отчетностью и DCF
- Справочник по каждой метрике на английском и русском

**ETFs** - полный список в [возможностях ETFs](https://github.com/daggerok/ETFs#vozmozhnosti)
- Все ETF 29 брендов в одной сортируемой таблице
- Общий Watchlist с суммарными позициями
- Overview, Holdings, History и Distributions по каждому фонду

**Скрипты**
- `install.sh` клонирует хаб ETFs, Stocks, 29 брендов и репозитории данных, которые читает приложение, и ставит bun, если его нет
- `update.sh` подтягивает `main` каждого клонированного репозитория и к каждой ошибке пишет команды, которые ее исправят
- `update-data.sh` обновляет данные Stocks и брендов, коммитит и публикует их, см. [Обновление данных](#obnovlenie-dannyh)
- `update-data.sh --tradingview` загружает более свежие значения из твоей сессии TradingView для локального приложения, `--publish` еще и публикует их, см. [Значения из TradingView](#tradingview-ru)
- `clean.sh` удаляет клонированные репозитории, но не тот, где есть несохраненная работа или связанный git worktree; `-n` только показывает, что будет удалено
- `sec-ua.sh` копирует контакт для SEC в секрет каждого клонированного репозитория, у которого есть workflow данных
- `build-apps.sh` собирает приложения для локального сервера
- Каждый скрипт работает из любой папки и имеет `--help`; `install.sh`, `update.sh`, `update-data.sh` и `clean.sh` еще принимают `-p N` для параллельной работы

**Локальный сервер**
- `bun run serve` собирает и запускает оболочку и оба приложения с клонированными данными на http://localhost:1234
- `bun run dev` пересобирает при каждом изменении через `parcel watch`
- Данные не копируются: каждое приложение читает репозиторий, которому они принадлежат
- Приложение, которое не клонировано, открывается с GitHub Pages

[к оглавлению](#toc)

<a id="zapusk"></a>
## Запуск для разработки

```bash
git clone https://github.com/daggerok/investments && cd investments
./scripts/install.sh --depth 1   # клонирует ETFs, Stocks, 29 брендов и репозитории данных
bun run serve                    # http://localhost:1234
bun test
bun run build-github-pages       # сборка для публикации в dist/
```

- Стек: Bun, Parcel, Tailwind CSS 4 и обычный TypeScript: `src/index.html`, `src/index.css`, `src/main.ts`, `src/route.ts` и `src/theme.ts`. Каждое приложение проверяется в своем репозитории
- Данные лежат только в своем репозитории; какие репозитории данных клонировать, написано в `package.json` `dataDeps.reads`
- `PORT=4000 bun run serve` меняет порт; с `?api=remote` оба приложения читают GitHub Pages, с `?api=local` только локальные данные
- Публикация: push в `main` собирает оболочку и выкладывает ее на GitHub Pages

[к оглавлению](#toc)

<a id="obnovlenie-dannyh"></a>
## Обновление данных

```bash
./scripts/update-data.sh                 # все, что клонировано, сначала Stocks
./scripts/update-data.sh iShares,Schwab  # только эти репозитории
./scripts/update-data.sh -l 3 Stocks,AAM # проба на 3 фондах или акциях в каждом
```

- У бренда это коммит и push его `api/<feed>`, у Stocks публикация сайта в `gh-pages`, так же, как делают их workflow на GitHub
- `-p N` - сколько репозиториев обновлять сразу (по умолчанию 3), `--list` только печатает список, `--no-push` оставляет новые данные на твоей машине
- `-l N` - пробный запуск: не больше N фондов или акций на репозиторий, ничего не коммитится и не публикуется, данные бренда удаляются, а данные Stocks остаются локально
- `--watch` повторяет запуск до Ctrl-C, `--interval=N` задает N минут между запусками (по умолчанию 0, после неудачного 30 секунд)
- У каждого флага есть переменная окружения: `UPDATE_DATA_PARALLEL`, `UPDATE_DATA_LIST=1`, `UPDATE_DATA_NO_PUSH=1`, `UPDATE_DATA_LIMIT`, `UPDATE_DATA_WATCH=1`, `UPDATE_DATA_INTERVAL`, `UPDATE_DATA_TRADINGVIEW=1`, `UPDATE_DATA_PUBLISH=1`
- Каждый запуск сохраняется в `logs/update-data/<date>_<time>/`, лог на репозиторий и сводка, хранятся последние 30 запусков; каждая строка начинается с репозитория, дальше ровными колонками идут прогресс `n/N`, тикер, статус и подробности
- Репозиторий не на `main`, с незакоммиченными изменениями вне данных, с локальными коммитами не `chore(data):` или занятый другим запуском пропускается, и скрипт об этом сообщает
- Ctrl-C или `kill <pid>` останавливает весь запуск

<a id="tradingview-ru"></a>
### Значения из TradingView

```bash
./scripts/update-data.sh --tradingview                              # только для локального приложения
TICKERS="SCHD AAPL" ./scripts/update-data.sh --tradingview --publish # опубликовать эти два
```

- Работает только на твоей машине, никогда в CI, и требует скрипты приватного workspace рядом с этим репозиторием и твою сессию TradingView
- Для ETF загружает цену, NAV, AUM и дивидендные показатели, новые дни истории цен и список позиций, если TradingView отдает его целиком и он датирован позже опубликованного
- Для акции загружает цену, оценку стоимости по капитализации и дивидендные показатели
- Без `--publish` значения остаются в игнорируемой git папке `.tradingview/`, ничего не коммитится и не публикуется: `bun run serve` показывает их поверх опубликованных данных там, где они не старее, `TRADINGVIEW_OVERLAY=0` это выключает
- С `--publish` проверенные в этом раунде тикеры еще записываются в данные своих репозиториев и публикуются: коммит и push на каждый бренд, публикация `gh-pages` для Stocks. Файлы остальных тикеров не меняются, запуск без новых данных ничего не коммитит
- `TICKERS` называет тикеры, без него раунд проходит по всем; `--publish` не работает вместе с `-l` и `--no-push`
- 60 минут запуски на GitHub не трогают опубликованный тикер, его время хранится в `api/<feed>/tradingview.json`. После этого следующий запуск снова обновляет его из своих источников, так что значение из TradingView может быть заменено; обычный `update-data.sh` на твоей машине этих 60 минут не ждет

[к оглавлению](#toc)

<a id="licenziya"></a>
## Лицензия

MIT, см. [LICENSE](LICENSE)

Независимый неофициальный инструмент, не связан ни с одним эмитентом ETF или компанией из списка. Он объединяет публичные данные репозиториев daggerok, собранные с открытых страниц эмитентов, из отчетов SEC EDGAR и Yahoo Finance, для некоторых тикеров еще и из TradingView. Ничто здесь не является инвестиционной рекомендацией

[к оглавлению](#toc)
