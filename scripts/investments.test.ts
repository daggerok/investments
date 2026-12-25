/// <reference types="bun" />
import { afterAll, beforeAll, describe, expect, test } from 'bun:test';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { dataRepos, resolveRequest } from './serve';
import { frameUrl, parseRoute } from '../src/route';
import { firstThemeMode, isDarkTheme, isThemeMode, startThemeMode } from '../src/theme';

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8');
const html = read('../src/index.html');
const main = read('../src/main.ts');
const repos = (script: string) => (read(script).match(/^REPOS=\(([^)]*)\)/m)?.[1] ?? '').split(/\s+/).filter(Boolean);

describe('shell page', () => {
  test('every element main.ts reads by id exists in index.html', () => {
    const wanted = [...new Set([...main.matchAll(/\bbyId\('([^']+)'\)/g)].map((m) => m[1]))];
    for (const app of ['etfs', 'stocks']) wanted.push(`frame-${app}`, `tab-${app}`);
    expect(wanted.length).toBeGreaterThan(4);
    expect(wanted.filter((id) => !html.includes(`id="${id}"`))).toEqual([]);
  });

  test('every app has a tab and a frame, and the theme keys are the ones the apps use', () => {
    for (const [id, key] of [['etfs', 'etf-hub-theme'], ['stocks', 'stocks-theme']]) {
      expect(html).toContain(`data-app="${id}"`);
      expect(main).toContain(`themeKey: '${key}'`);
      expect(html).toContain(`'${key}'`);
    }
  });
});

describe('scripts', () => {
  test('install.sh and clean.sh know the same repos: the ETFs hub, Stocks and 29 brands', () => {
    const installed = repos('./install.sh');
    expect(installed).toEqual(repos('./clean.sh'));
    expect(installed.slice(0, 2)).toEqual(['ETFs', 'Stocks']);
    expect(installed.length).toBe(31);
    expect(new Set(installed.map((repo) => repo.toLowerCase())).size).toBe(31);
  });

  test('data repos: install.sh, update.sh and clean.sh against local bare repos', () => {
    const run = spawnSync('bash', [join(__dirname, 'data-repos.test.sh')], { encoding: 'utf8' });
    expect(run.stdout + run.stderr).toContain('32 checks, 0 failed');
    expect(run.status).toBe(0);
  }, 300000);

  test('update-data.sh flags: -l limit, -p parallel, --list, their env vars, and a limit run that commits nothing', () => {
    const run = spawnSync('bash', [join(__dirname, 'update-data-flags.test.sh')], { encoding: 'utf8' });
    expect(run.stdout + run.stderr).toMatch(/\n\d+ checks, 0 failed\n/);
    expect(run.status).toBe(0);
  }, 300000);

  test('local work: update-data.sh, update.sh and clean.sh never publish, lose or break it', () => {
    const run = spawnSync('bash', [join(__dirname, 'local-work.test.sh')], { encoding: 'utf8' });
    expect(run.stdout + run.stderr).toMatch(/\n\d+ checks, 0 failed\n/);
    expect(run.status).toBe(0);
  }, 300000);
});

describe('serve.ts resolveRequest', () => {
  let root = '';
  const file = (path: string) => {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), path);
  };

  beforeAll(() => {
    root = mkdtempSync(join(tmpdir(), 'investments-serve-'));
    for (const path of [
      'dist/index.html', 'dist/main.js',
      'ETFs/dist/index.html', 'ETFs/dist/ETFs.js',
      'AAM/api/aam/index.json', 'AAM/README.md',
      'Stocks/dist/index.html', 'Stocks/api/stocks/index.json',
      'compounders-scores/api/index.json', 'compounders-scores/README.md',
    ]) file(path);
    writeFileSync(join(root, 'package.json'), JSON.stringify({ dataDeps: { reads: ['compounders-scores'] } }));
  });
  afterAll(() => rmSync(root, { recursive: true, force: true }));

  const at = (path: string) => ({ file: join(root, path) });

  test('the shell is served from dist', () => {
    expect(resolveRequest(root, '/')).toEqual(at('dist/index.html'));
    expect(resolveRequest(root, '/main.js')).toEqual(at('dist/main.js'));
  });

  test('the apps are served from their own dist, and need the trailing slash', () => {
    expect(resolveRequest(root, '/ETFs/')).toEqual(at('ETFs/dist/index.html'));
    expect(resolveRequest(root, '/ETFs/ETFs.js')).toEqual(at('ETFs/dist/ETFs.js'));
    expect(resolveRequest(root, '/Stocks/')).toEqual(at('Stocks/dist/index.html'));
    expect(resolveRequest(root, '/ETFs', '?api=local')).toEqual({ redirect: '/ETFs/?api=local' });
  });

  test('brand feeds are read from the brand folders next to the hub, the Stocks feed from Stocks/api', () => {
    expect(resolveRequest(root, '/ETFs/AAM/api/aam/index.json')).toEqual(at('AAM/api/aam/index.json'));
    expect(resolveRequest(root, '/Stocks/api/stocks/index.json')).toEqual(at('Stocks/api/stocks/index.json'));
  });

  test('a missing brand or file is a 404, so the apps fall back to GitHub Pages; only api/ of a brand is exposed', () => {
    expect(resolveRequest(root, '/ETFs/Tema/api/tema/index.json')).toBeNull();
    expect(resolveRequest(root, '/ETFs/AAM/README.md')).toBeNull();
    expect(resolveRequest(root, '/Stocks/api/stocks/missing.json')).toBeNull();
  });

  test('a data repo clone serves only its api/ folder', () => {
    expect(dataRepos(root)).toEqual(['compounders-scores']);
    expect(resolveRequest(root, '/compounders-scores/api/index.json')).toEqual(at('compounders-scores/api/index.json'));
    expect(resolveRequest(root, '/compounders-scores/api/nope.json')).toBeNull();
    expect(resolveRequest(root, '/compounders-scores/')).toBeNull();
    expect(resolveRequest(root, '/compounders-scores/README.md')).toBeNull();
    expect(resolveRequest(root, '/compounders-scores/api/../package.json')).toBeNull();
    const bare = mkdtempSync(join(tmpdir(), 'investments-serve-bare-'));
    try { expect(dataRepos(bare)).toEqual([]); } finally { rmSync(bare, { recursive: true, force: true }); }
  });

  test('an app that is not built is sent to its GitHub Pages site', () => {
    rmSync(join(root, 'Stocks/dist'), { recursive: true });
    expect(resolveRequest(root, '/Stocks/', '?api=remote')).toEqual({ redirect: 'https://daggerok.github.io/Stocks/?api=remote' });
    expect(resolveRequest(root, '/Stocks/api/stocks/index.json')).toEqual(at('Stocks/api/stocks/index.json'));
  });

  test('paths outside the folder are refused', () => {
    for (const path of ['/../etc/passwd', '/%2e%2e/etc/passwd', '/ETFs/../../x', '/a%5c..%5cb', '/%E0%A4%A']) expect(resolveRequest(root, path)).toBeNull();
  });
});

describe('serve.ts --watch', () => {
  test('a taken port ends the script with no watcher started', () => {
    const root = mkdtempSync(join(tmpdir(), 'investments-watch-'));
    const busy = Bun.serve({ port: 0, fetch: () => new Response('busy') });
    try {
      for (const dir of ['scripts', 'bin', 'node_modules']) mkdirSync(join(root, dir));
      for (const name of ['serve.ts', 'tradingview-overlay.ts']) writeFileSync(join(root, 'scripts', name), read(`./${name}`));
      writeFileSync(join(root, 'bin/bunx'), `#!/bin/sh\ntouch "${join(root, 'watcher-started')}"\n`, { mode: 0o755 });
      const run = spawnSync(process.execPath, [join(root, 'scripts/serve.ts'), '--watch'], {
        encoding: 'utf8',
        env: { ...process.env, PORT: String(busy.port), PATH: `${join(root, 'bin')}:${process.env.PATH}` },
      });
      expect(run.status).not.toBe(0);
      expect(existsSync(join(root, 'watcher-started'))).toBe(false);
    } finally {
      busy.stop(true);
      rmSync(root, { recursive: true, force: true });
    }
  }, 60000);
});

describe('shell start (src/main.ts in a stub page)', () => {
  let code = '';
  beforeAll(async () => {
    const built = await Bun.build({ entrypoints: [join(__dirname, '../src/main.ts')], target: 'browser' });
    code = await built.outputs[0].text();
  });

  const open = (saved: Record<string, string>, hash = '') => {
    const store = new Map(Object.entries(saved));
    const node = () => ({ hidden: false, tabIndex: 0, textContent: '', href: '', setAttribute() {}, getAttribute: () => null, addEventListener() {} });
    const location = { hash, search: '', hostname: 'localhost', href: 'http://localhost:1234/' };
    const replaced: string[] = [];
    const page = {
      window: { addEventListener() {}, matchMedia: () => null },
      document: { title: '', getElementById: node, documentElement: { classList: { toggle() {} }, dataset: {}, style: {} } },
      localStorage: { getItem: (key: string) => store.get(key) ?? null, setItem: (key: string, value: string) => { store.set(key, value); } },
      history: { state: null, replaceState: (_state: unknown, _title: string, url: string) => { replaced.push(url); location.hash = url; } },
      location,
    };
    new Function(...Object.keys(page), code)(...Object.values(page));
    return { store, replaced };
  };

  test('a theme chosen in an app while the shell was closed wins, and reaches every key', () => {
    const { store } = open({ 'investments-theme': 'light', 'etf-hub-theme': 'light', 'stocks-theme': 'dark' });
    expect(['investments-theme', 'etf-hub-theme', 'stocks-theme'].map((key) => store.get(key))).toEqual(['dark', 'dark', 'dark']);
  });

  test('the address names the first tab, so Back can return to it; an address with a tab stays', () => {
    expect(open({}).replaced).toEqual(['#etfs']);
    expect(open({ 'investments-tab': 'stocks' }).replaced).toEqual(['#stocks']);
    expect(open({}, '#stocks/ticker=AAPL').replaced).toEqual([]);
  });
});

describe('route', () => {
  test('the tab and the address handed to the app', () => {
    expect(parseRoute('#stocks/ticker=AAPL')).toEqual({ id: 'stocks', sub: 'ticker=AAPL' });
    expect(parseRoute('#ETFS')).toEqual({ id: 'etfs', sub: '' });
    expect(parseRoute('')).toEqual({ id: '', sub: '' });
    expect(frameUrl('https://daggerok.github.io/Stocks/', 'ticker=BRK.B')).toBe('https://daggerok.github.io/Stocks/#ticker=BRK.B');
    expect(frameUrl('./Stocks/', '')).toBe('./Stocks/');
  });
});

describe('theme', () => {
  test('the first valid mode of the shell key and the app keys, else system', () => {
    expect(firstThemeMode([null, 'junk', 'dark'])).toBe('dark');
    expect(firstThemeMode([null, null, null])).toBe('system');
    expect(firstThemeMode(['system', 'dark'])).toBe('system');
    expect(['light', 'dark', 'system', 'auto', 'true', null].map(isThemeMode)).toEqual([true, true, true, false, false, false]);
  });

  test('the start mode: an app key that differs from the shell was chosen in that app; the boot script agrees', () => {
    expect(startThemeMode('light', ['light', 'dark'])).toBe('dark');
    expect(startThemeMode('light', ['system', null])).toBe('system');
    expect(startThemeMode('dark', ['dark', 'junk'])).toBe('dark');
    expect(startThemeMode(null, [null, 'light'])).toBe('light');
    const boot = html.match(/<script id="theme-boot">([\s\S]*?)<\/script>/)?.[1] ?? '';
    const values = [null, 'junk', 'light', 'dark', 'system'];
    for (const shell of values) for (const etfs of values) for (const stocks of values) {
      const store: Record<string, string | null> = { 'investments-theme': shell, 'etf-hub-theme': etfs, 'stocks-theme': stocks };
      const root = { classList: { toggle() {} }, dataset: { themeMode: '' }, style: {} };
      new Function('localStorage', 'window', 'document', boot)({ getItem: (key: string) => store[key] }, {}, { documentElement: root });
      expect(root.dataset.themeMode).toBe(startThemeMode(shell, [etfs, stocks]));
    }
  });

  test('the look in use: a fixed mode wins, system follows the OS', () => {
    expect([isDarkTheme('light', true), isDarkTheme('dark', false), isDarkTheme('system', true), isDarkTheme('system', false)]).toEqual([false, true, true, false]);
  });

  test('the shell no longer clicks inside an app frame, and the boot script knows the three keys and modes', () => {
    expect(main).not.toContain('.click()');
    expect(main).not.toContain('contentDocument');
    expect(html).toContain("keys = ['investments-theme', 'etf-hub-theme', 'stocks-theme']");
    expect(html).toContain("v === 'light' || v === 'dark' || v === 'system'");
  });
});
