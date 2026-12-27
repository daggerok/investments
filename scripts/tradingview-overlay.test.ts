/// <reference types="bun" />
/// <reference types="node" />
import { describe, expect, test } from 'bun:test';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { appliedLine, applyPatches, mergeByTicker, mergeIndex, mergeMeta, mergeSheetRows, overlayFor, sheetPatch, type Sheet, type TvPatch } from './tradingview-overlay';

const row = (ticker: string) => ({ ticker, asOfDate: 'Dec 23 2026', nav: '$10.00', navValue: 10, closePrice: '$10.00', closePriceValue: 10, metrics: { range52wAsOf: '2026-12-23', week52High: 11 } });
const index = () => ({ generatedAt: '2026-12-24T07:00:00Z', funds: [row('AAA'), row('BBB')] });
const patch = (asOf: string): TvPatch => ({
  schemaVersion: 1, repo: 'Demo', ticker: 'AAA', updated: '2026-12-24T22:00:00Z', tvSymbol: 'AMEX:AAA',
  groups: { price: { source: 'tradingview', asOf, row: { closePrice: '$12.00', closePriceValue: 12 }, metrics: { week52High: 12 }, ranges: { asOf } } },
});

describe('tradingview overlay', () => {
  test('the line of a round names ten tickers and counts the rest', () => {
    const tickers = Array.from({ length: 12 }, (_, i) => `T${i}`);
    const done = { tickers: tickers.concat('U'), files: 1, stamped: true, changed: Object.fromEntries(tickers.map((t) => [t, ['price' as const]])) };
    expect(appliedLine(done)).toMatch(/^T0 \(price\), .*T9 \(price\) and 2 more; unchanged 1$/);
    expect(appliedLine(done, Infinity)).toContain('T11 (price); unchanged 1');
  });

  test('a patch of one fund leaves the other row as it was; the same day wins', () => {
    const out = mergeIndex(index(), [patch('2026-12-23')], '2026-12-24T22:00:00Z') as ReturnType<typeof index>;
    expect(out.funds[1]).toEqual(row('BBB'));
    expect(out.funds[0].closePriceValue).toBe(12);
    expect(out.funds[0].metrics).toEqual({ range52wAsOf: '2026-12-23', week52High: 12 });
    expect(out.generatedAt).toBe('2026-12-24T22:00:00Z');
  });

  test('an older patch changes nothing, generatedAt included', () => {
    expect(mergeIndex(index(), [patch('2026-12-22')], '2026-12-24T22:00:00Z')).toEqual(index());
    const ranges = { generatedAt: '2026-12-24T07:00:00Z', ranges: { AAA: { asOf: '2026-12-23' } } };
    expect(mergeByTicker(ranges, 'ranges', [patch('2026-12-22')])).toEqual(ranges);
  });

  test('meta.json takes the values in the shape the brand publishes', () => {
    const meta = { ticker: 'AAA', marketPrice: { display: '$10.00', value: 10, asOfDate: 'Dec 23 2026' } };
    expect(mergeMeta(meta, patch('2026-12-24')).marketPrice).toEqual({ display: '$12.00', value: 12, asOfDate: 'Dec 24 2026' });
  });

  test('a Stocks meta.json takes the price and meta.market, other market fields stay', () => {
    const meta = { ticker: 'AAA', price: 10, asOfDate: '2026-12-23', market: { price: 10, returns: { perf1d: 1, siAnn: 7 }, annualDps: [1] } };
    const tv = patch('2026-12-24');
    tv.groups.price = { source: 'tradingview', asOf: '2026-12-24', row: { price: 12, asOfDate: '2026-12-24' }, market: { price: 12, returns: { perf1d: 2 } } };
    expect(mergeMeta(meta, tv)).toEqual({ ticker: 'AAA', price: 12, asOfDate: '2026-12-24', market: { price: 12, returns: { perf1d: 2, siAnn: 7 }, annualDps: [1] } });
  });

  test('serves the merged index; a broken patch file leaves the published row and warns once', () => {
    const root = mkdtempSync(join(tmpdir(), 'tv-overlay-'));
    const warn = console.warn;
    const warnings: string[] = [];
    console.warn = (text: string) => { warnings.push(text); };
    try {
      mkdirSync(join(root, 'Demo', 'api', 'demo'), { recursive: true });
      mkdirSync(join(root, '.tradingview', 'Demo'), { recursive: true });
      const file = join(root, 'Demo', 'api', 'demo', 'index.json');
      writeFileSync(file, JSON.stringify(index()));
      writeFileSync(join(root, '.tradingview', 'Demo', 'AAA.json'), JSON.stringify(patch('2026-12-24')));
      writeFileSync(join(root, '.tradingview', 'Demo', 'BBB.json'), '{broken');
      const out = JSON.parse(overlayFor(root, file)!);
      expect(out.funds[0].closePriceValue).toBe(12);
      expect(out.funds[1]).toEqual(row('BBB'));
      expect(warnings.length).toBe(1);
      expect(overlayFor(join(root, 'none'), join(root, 'none', 'Demo', 'api', 'demo', 'index.json'))).toBeNull();
    } finally {
      console.warn = warn;
      rmSync(root, { recursive: true, force: true });
    }
  });

  test('the Pages build never reads the local folder', () => {
    const root = join(__dirname, '..');
    const files = ['package.json', 'scripts/build-apps.sh', '.github/workflows'].map((f) => join(root, f));
    expect(readFileSync(files[0], 'utf8')).not.toContain('tradingview');
    expect(readFileSync(files[1], 'utf8')).not.toContain('tradingview');
  });
});

describe('tradingview overlay: holdings and history sheets', () => {
  const HISTORY = ['Date', 'Close', 'Adj Close', 'Volume'];
  const day = (date: string) => ({ Date: date, Close: '1', 'Adj Close': '1', Volume: '' });
  const sheet = (rows: unknown[]): Sheet => ({ template: {}, headers: HISTORY, rows });
  const history = { source: 'tradingview' as const, asOf: '2026-12-23', history: [day('2026-12-23'), day('2026-12-22')] };
  const holdings = { source: 'tradingview' as const, asOf: '2026-12-23', holdings: { rows: [{ Ticker: 'A', Weight: '60' }, { Ticker: 'B', Weight: '40' }, { Ticker: 'C', Weight: '0' }] } };
  const tv = (): TvPatch => ({ schemaVersion: 1, repo: 'Demo', ticker: 'AAA', updated: '2026-12-24T22:00:00Z', tvSymbol: 'AMEX:AAA', groups: { history, holdings } });
  const dates = (rows: unknown[]) => rows.map((r) => (r as { Date: string }).Date);

  test('descending history gets the new row first, ascending last; arrays stay arrays', () => {
    expect(dates(mergeSheetRows(sheet([day('2026-12-21'), day('2026-12-20')]), 'history', history))).toEqual(['2026-12-23', '2026-12-22', '2026-12-21', '2026-12-20']);
    expect(dates(mergeSheetRows(sheet([day('2026-12-20'), day('2026-12-21')]), 'history', history))).toEqual(['2026-12-20', '2026-12-21', '2026-12-22', '2026-12-23']);
    const arrays = mergeSheetRows(sheet([['2026-12-20', '1', '1', '']]), 'history', history);
    expect(arrays[1]).toEqual(['2026-12-22', '1', '1', '']);
  });

  test('only days after the published newest one and holdings not older than published stay', () => {
    const meta = { holdings: { pages: ['holdings/001.json'], asOfDate: 'Dec 17 2026' } };
    expect(sheetPatch(tv(), meta, '2026-12-22').groups.history!.history).toEqual([day('2026-12-23')]);
    expect(sheetPatch(tv(), meta, '2026-12-23').groups.history).toBeUndefined();
    expect(sheetPatch(tv(), meta, null).groups.holdings).toEqual(holdings);
    expect(sheetPatch(tv(), { holdings: { pages: ['holdings/001.json'], asOfDate: '24-Dec-2026' } }, null).groups.holdings).toBeUndefined();
  });

  test('serves merged meta, pages in the published page size and the extra page', () => {
    const root = mkdtempSync(join(tmpdir(), 'tv-sheets-'));
    try {
      const fund = join(root, 'Demo', 'api', 'demo', 'funds', 'AAA');
      mkdirSync(join(fund, 'holdings'), { recursive: true });
      mkdirSync(join(fund, 'history'), { recursive: true });
      mkdirSync(join(root, '.tradingview', 'Demo'), { recursive: true });
      const meta = {
        asOfDate: 'Dec 23 2026',
        holdings: { pages: ['holdings/001.json'], pageSize: 2, totalRows: 1, asOfDate: '2026-12-17', marketValueBasis: 'issuer weights x net assets', sourceKind: 'issuer CSV', weightNote: 'the fund page column' },
        history: { pages: ['history/001.json'], pageSize: 2, totalRows: 2, asOf: '2026-12-21' },
      };
      writeFileSync(join(fund, 'meta.json'), JSON.stringify(meta));
      writeFileSync(join(fund, 'holdings', '001.json'), JSON.stringify({ page: 1, totalRows: 1, headers: ['Ticker', 'Weight'], rows: [{ Ticker: 'OLD', Weight: '100' }] }));
      writeFileSync(join(fund, 'history', '001.json'), JSON.stringify({ page: 1, totalRows: 2, headers: HISTORY, rows: [day('2026-12-21'), day('2026-12-20')] }));
      writeFileSync(join(root, '.tradingview', 'Demo', 'AAA.json'), JSON.stringify(tv()));
      const read = (...parts: string[]) => JSON.parse(overlayFor(root, join(fund, ...parts)) || 'null');
      const served = read('meta.json');
      expect(served.holdings).toEqual({ pages: ['holdings/001.json', 'holdings/002.json'], pageSize: 2, totalRows: 3, asOfDate: '2026-12-23', source: 'TradingView' });
      expect(served.history.pages).toEqual(['history/001.json', 'history/002.json']);
      expect(served.history.totalRows).toBe(4);
      expect(read('history', '001.json').rows).toEqual([day('2026-12-23'), day('2026-12-22')]);
      expect(read('history', '002.json')).toMatchObject({ page: 2, totalRows: 4, rows: [day('2026-12-21'), day('2026-12-20')] });
      expect(read('holdings', '002.json').rows).toEqual([{ Ticker: 'C', Weight: '0' }]);
      expect(read('holdings', '003.json')).toBeNull();
      const index = join(root, 'Demo', 'api', 'demo', 'index.json');
      writeFileSync(index, JSON.stringify({ generatedAt: '2026-12-22T00:00:00Z', funds: [{ ticker: 'AAA', holdings: 1, history: 2 }] }));
      expect(JSON.parse(overlayFor(root, index)!).funds[0]).toEqual({ ticker: 'AAA', holdings: 3, history: 4 });
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});

describe('tradingview overlay: publish writes the feed', () => {
  // the formats the feeds use: an indented index and meta, ranges with one symbol per line
  const feed = () => {
    const api = mkdtempSync(join(tmpdir(), 'tv-publish-'));
    const put = (path: string, text: string) => { mkdirSync(join(api, path, '..'), { recursive: true }); writeFileSync(join(api, path), text); };
    put('index.json', `${JSON.stringify(index(), null, 2)}\n`);
    put('ranges.json', '{\n"generatedAt": "2026-12-24T07:00:00Z",\n"ranges": {\n"AAA": {"asOf":"2026-12-23"},\n"BBB": {"asOf":"2026-12-23"}\n}\n}\n');
    ['AAA', 'BBB'].forEach((t) => put(`funds/${t}/meta.json`, `${JSON.stringify({ ticker: t, asOfDate: 'Dec 23 2026', nav: { display: '$10.00', value: 10 } }, null, 2)}\n`));
    return { api, text: (path: string) => readFileSync(join(api, path), 'utf8') };
  };
  const newDay = (): TvPatch => {
    const tv = patch('2026-12-24');
    tv.groups.price!.ranges = { asOf: '2026-12-24' };
    return tv;
  };
  const now = new Date('2026-12-24T22:00:00Z');

  test('only the patched ticker changes; a second publish writes nothing', () => {
    const { api, text } = feed();
    try {
      const other = [text('funds/BBB/meta.json'), text('index.json').split('"BBB"')[1]];
      const done = applyPatches(api, [newDay()], '2026-12-24T22:00:00Z', now);
      expect(done).toEqual({ tickers: ['AAA'], files: 2, changed: { AAA: ['price'] }, stamped: true });
      expect([text('funds/BBB/meta.json'), text('index.json').split('"BBB"')[1]]).toEqual(other);
      expect(text('ranges.json')).toBe('{\n"generatedAt": "2026-12-24T22:00:00Z",\n"ranges": {\n"AAA": {"asOf":"2026-12-24"},\n"BBB": {"asOf":"2026-12-23"}\n}\n}\n');
      expect(JSON.parse(text('tradingview.json'))).toEqual({ version: 1, tickers: { AAA: now.toISOString() } });
      const after = text('index.json');
      expect(applyPatches(api, [newDay()], '2026-12-24T22:10:00Z', new Date('2026-12-24T22:10:00Z'))).toMatchObject({ files: 0, stamped: false });
      expect(text('index.json')).toBe(after);
      // a stamp older than 20 minutes is renewed, with the generatedAt the Stocks restore compares
      expect(applyPatches(api, [newDay()], '2026-12-24T22:30:00Z', new Date('2026-12-24T22:30:00Z'))).toMatchObject({ files: 0, stamped: true });
      expect(JSON.parse(text('index.json')).generatedAt).toBe('2026-12-24T22:30:00Z');
    } finally {
      rmSync(api, { recursive: true, force: true });
    }
  });

  test('a patch older than the published data writes and stamps nothing', () => {
    const { api, text } = feed();
    try {
      const before = text('index.json');
      expect(applyPatches(api, [patch('2026-12-22')], '2026-12-24T22:00:00Z', now)).toEqual({ tickers: ['AAA'], files: 0, changed: {}, stamped: false });
      expect(text('index.json')).toBe(before);
      expect(existsSync(join(api, 'tradingview.json'))).toBe(false);
    } finally {
      rmSync(api, { recursive: true, force: true });
    }
  });
});
