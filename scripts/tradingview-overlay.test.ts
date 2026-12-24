/// <reference types="bun" />
/// <reference types="node" />
import { describe, expect, test } from 'bun:test';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { mergeByTicker, mergeIndex, mergeMeta, overlayFor, type TvPatch } from './tradingview-overlay';

const row = (ticker: string) => ({ ticker, asOfDate: 'Dec 23 2026', nav: '$10.00', navValue: 10, closePrice: '$10.00', closePriceValue: 10, metrics: { range52wAsOf: '2026-12-23', week52High: 11 } });
const index = () => ({ generatedAt: '2026-12-24T07:00:00Z', funds: [row('AAA'), row('BBB')] });
const patch = (asOf: string): TvPatch => ({
  schemaVersion: 1, repo: 'Demo', ticker: 'AAA', updated: '2026-12-24T22:00:00Z', tvSymbol: 'AMEX:AAA',
  groups: { price: { source: 'tradingview', asOf, row: { closePrice: '$12.00', closePriceValue: 12 }, metrics: { week52High: 12 }, ranges: { asOf } } },
});

describe('tradingview overlay', () => {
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
