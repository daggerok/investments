/// <reference types="bun" />
/// <reference types="node" />
/**
 * The local TradingView data over the published feeds, in the local app only (serve.ts). The workspace tool writes one patch
 * per ticker into `.tradingview/<Repo>/<TICKER>.json` (gitignored); this file merges them into what is served. Pure merge
 * functions, no network, nothing is written and Pages builds never see the folder. `TRADINGVIEW_OVERLAY=0` turns it off.
 */
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';

export type Source = 'tradingview' | 'yahoo';
export type GroupName = 'price' | 'nav' | 'dividends' | 'valuation' | 'holdings' | 'history';
export type Row = Record<string, unknown>;
export type Feed = Record<string, unknown>;

export interface GroupPatch {
  source: Source;
  /** YYYY-MM-DD */
  asOf: string;
  /** top level fields of the index row and of meta.json */
  row?: Row;
  metrics?: Row;
  /** Stocks only, meta.market */
  market?: Row;
  /** the entry of ranges.json and candles.json */
  ranges?: unknown;
  candles?: unknown;
  holdings?: { rows: Record<string, string>[] };
  history?: Record<string, string>[];
}

export interface TvPatch {
  schemaVersion: 1;
  repo: string;
  ticker: string;
  updated: string;
  tvSymbol: string | null;
  groups: Partial<Record<GroupName, GroupPatch>>;
}

export const PATCH_DIR = '.tradingview';
const GROUPS: GroupName[] = ['price', 'nav', 'dividends', 'valuation', 'holdings', 'history'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const isObject = (value: unknown): value is Row => Boolean(value) && typeof value === 'object' && !Array.isArray(value);
const two = (n: number): string => (n < 10 ? `0${n}` : String(n));

/** A published date (`2026-12-23`, `Dec 23 2026`, `Dec 16, 2026`) as YYYY-MM-DD, null for anything else. */
export function isoDay(value: unknown): string | null {
  const text = typeof value === 'string' ? value.trim() : '';
  const iso = /^(\d{4}-\d{2}-\d{2})/.exec(text);
  if (iso) return iso[1];
  const word = /^([A-Za-z]{3})[a-z]*\.? (\d{1,2}),? (\d{4})$/.exec(text);
  const month = word ? MONTHS.indexOf(word[1]) + 1 : 0;
  return word && month ? `${word[3]}-${two(month)}-${two(Number(word[2]))}` : null;
}

/** `iso` written the way the published date `sample` is written. */
export function dayLike(iso: string, sample: unknown): string {
  if (typeof sample !== 'string' || /^\d{4}-/.test(sample)) return iso;
  const comma = sample.indexOf(',') >= 0 ? ',' : '';
  return `${MONTHS[Number(iso.slice(5, 7)) - 1]} ${iso.slice(8, 10)}${comma} ${iso.slice(0, 4)}`;
}

/** The published day a group is compared with: of the price the 52-week day, of everything else `asOfDate`. */
function publishedDay(target: Row, name: GroupName): string | null {
  const metrics = isObject(target.metrics) ? target.metrics : {};
  const nav = isObject(target.nav) ? target.nav : {};
  const market = isObject(target.marketPrice) ? target.marketPrice : {};
  if (name === 'price') return isoDay(metrics.range52wAsOf) || isoDay(market.asOfDate) || isoDay(target.asOfDate);
  return isoDay(target.asOfDate) || isoDay(nav.asOfDate);
}

/** The groups of a patch that are not older than what is published (TradingView first on a tie). */
function applicable(target: Row, patch: TvPatch): GroupName[] {
  return GROUPS.filter((name) => {
    const group = patch.groups[name];
    if (!group) return false;
    const day = publishedDay(target, name);
    return !day || group.asOf >= day;
  });
}

export function mergeRow(row: Row, patch: TvPatch): { row: Row; applied: GroupName[] } {
  const applied = applicable(row, patch);
  if (!applied.length) return { row, applied };
  const out: Row = { ...row };
  applied.forEach((name) => {
    const group = patch.groups[name]!;
    Object.assign(out, group.row);
    if (group.metrics && isObject(out.metrics)) out.metrics = { ...out.metrics, ...group.metrics };
  });
  return { row: out, applied };
}

const later = (published: unknown, updated: string): string =>
  typeof published === 'string' && Date.parse(published) > Date.parse(updated) ? published : updated;

/** The index file: rows of `funds` or `companies` with their patches. */
export function mergeIndex(index: Feed, patches: TvPatch[], updated: string): Feed {
  const key = Array.isArray(index.funds) ? 'funds' : 'companies';
  const rows = index[key];
  if (!Array.isArray(rows)) return index;
  const byTicker = new Map<string, TvPatch>(patches.map((p) => [p.ticker, p]));
  let changed = false;
  const merged = (rows as Row[]).map((row) => {
    const patch = byTicker.get(String(row.ticker));
    if (!patch) return row;
    const result = mergeRow(row, patch);
    if (result.applied.length) changed = true;
    return result.row;
  });
  return changed ? { ...index, generatedAt: later(index.generatedAt, updated), [key]: merged } : index;
}

/** ranges.json or candles.json: the entries of the patched tickers. */
export function mergeByTicker(file: Feed, key: 'ranges' | 'candles', patches: TvPatch[], updated?: string): Feed {
  const entries = file[key];
  if (!isObject(entries)) return file;
  const out: Row = { ...entries };
  let stamp = '';
  patches.forEach((patch) => {
    const price = patch.groups.price;
    const old = out[patch.ticker];
    const entry = price ? price[key] : undefined;
    if (!price || !entry || !isObject(old)) return;
    const day = isoDay(old.asOf);
    if (day && price.asOf < day) return;
    out[patch.ticker] = entry;
    if (patch.updated > stamp) stamp = patch.updated;
  });
  return stamp ? { ...file, generatedAt: later(file.generatedAt, updated || stamp), [key]: out } : file;
}

/** `meta.market` of Stocks: a key with fields of its own (returns, valuation) keeps the fields the patch does not carry. */
function mergeMarket(market: Row, patch: Row): Row {
  const out: Row = { ...market };
  Object.keys(patch).forEach((key) => {
    const old = out[key], value = patch[key];
    out[key] = isObject(old) && isObject(value) ? { ...old, ...value } : value;
  });
  return out;
}

/** `{display, value, asOfDate}` or a plain text, whichever the brand publishes; a field it does not publish is not added. */
function setValue(out: Row, key: string, display: unknown, value: unknown, day: string | null): void {
  const old = out[key];
  if (display === undefined) return;
  if (typeof old === 'string') out[key] = display;
  else if (isObject(old)) out[key] = { ...old, display, value, ...(day && 'asOfDate' in old ? { asOfDate: dayLike(day, old.asOfDate) } : {}) };
}

export function mergeMeta(meta: Row, patch: TvPatch): Row {
  const applied = applicable(meta, patch);
  if (!applied.length) return meta;
  const out: Row = { ...meta };
  applied.forEach((name) => {
    const group = patch.groups[name]!;
    const row = group.row || {};
    setValue(out, 'nav', row.nav, row.navValue, group.asOf);
    setValue(out, 'aum', row.aum, row.aumValue, group.asOf);
    setValue(out, 'premiumDiscount', row.premiumDiscount, row.premiumDiscountValue, group.asOf);
    setValue(out, 'marketPrice', row.closePrice, row.closePriceValue, group.asOf);
    if (typeof out.closePrice === 'string' && row.closePrice !== undefined) out.closePrice = row.closePrice;
    if (typeof out.asOfDate === 'string' && row.asOfDate !== undefined) out.asOfDate = row.asOfDate;
    if (typeof out.price === 'number' && typeof row.price === 'number') out.price = row.price;
    if (group.market && isObject(out.market)) out.market = mergeMarket(out.market, group.market);
    if (group.metrics && isObject(out.metrics)) out.metrics = { ...out.metrics, ...group.metrics };
  });
  return out;
}

const warned = new Set<string>();

function readPatch(path: string): TvPatch | null {
  try {
    const patch = JSON.parse(readFileSync(path, 'utf8')) as TvPatch;
    if (patch && patch.schemaVersion === 1 && typeof patch.ticker === 'string' && isObject(patch.groups)) return patch;
    throw new Error('not a patch');
  } catch (error) {
    if (existsSync(path) && !warned.has(path)) {
      warned.add(path);
      console.warn(`TradingView patch ignored, the published data shows: ${path}: ${(error as Error).message}`);
    }
    return null;
  }
}

const changedAt = (path: string): number => {
  try { return statSync(path).mtimeMs; } catch { return 0; }
};

const merged = new Map<string, { key: string; text: string }>();

/** The text to serve instead of `file` (a feed of a repo below `root`), null to serve the file as it is. */
export function overlayFor(root: string, file: string): string | null {
  if (process.env.TRADINGVIEW_OVERLAY === '0') return null;
  const parts = relative(root, file).split(sep);
  const [repo, api] = parts;
  if (api !== 'api') return null;
  const dir = join(root, PATCH_DIR, repo);
  if (!existsSync(dir)) return null;
  const name = parts[parts.length - 1];
  const list = parts.length === 4 && /^(index|ranges|candles)\.json$/.test(name);
  const meta = parts.length === 6 && name === 'meta.json' && (parts[3] === 'funds' || parts[3] === 'companies');
  if (!list && !meta) return null;
  try {
    if (meta) {
      const patch = readPatch(join(dir, `${parts[4]}.json`));
      if (!patch) return null;
      const published = JSON.parse(readFileSync(file, 'utf8')) as Row;
      const result = mergeMeta(published, patch);
      return result === published ? null : JSON.stringify(result);
    }
    const round = join(dir, '_round.json');
    const key = `${changedAt(file)}:${changedAt(round)}`;
    const cached = merged.get(file);
    if (cached && cached.key === key) return cached.text;
    const patches = readdirSync(dir).filter((n) => n.endsWith('.json') && n !== '_round.json').sort()
      .map((n) => readPatch(join(dir, n))).filter((p): p is TvPatch => p !== null);
    if (!patches.length) return null;
    const published = JSON.parse(readFileSync(file, 'utf8')) as Feed;
    let updated = '';
    try { updated = String((JSON.parse(readFileSync(round, 'utf8')) as Row).updated || ''); } catch { /* a round still running */ }
    if (!updated) updated = patches.map((p) => p.updated).sort()[patches.length - 1];
    const result = name === 'index.json' ? mergeIndex(published, patches, updated)
      : mergeByTicker(published, name === 'ranges.json' ? 'ranges' : 'candles', patches, updated);
    if (result === published) return null;
    const text = JSON.stringify(result);
    merged.set(file, { key, text });
    return text;
  } catch (error) {
    console.warn(`TradingView overlay failed, the published file shows: ${file}: ${(error as Error).message}`);
    return null;
  }
}
