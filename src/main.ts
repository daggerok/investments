/// <reference types="bun" />
import { frameUrl, parseRoute } from './route';
import { isDarkTheme, isThemeMode, startThemeMode } from './theme';

/**
 * @file Investments shell
 * One page with a tab per investment app. Every app is the real, unchanged
 * application of its own repo (ETFs hub, Stocks) shown in a frame, so each
 * keeps all of its functionality, its URL parameters and its saved state.
 *
 * Where the apps live (same rule as the ETFs hub feeds):
 *  - on github.io, or with ?api=remote: their GitHub Pages sites
 *  - anywhere else (`bun run serve`): ./ETFs/ and ./Stocks/ served by
 *    scripts/serve.ts from the cloned repos next to this one
 *  - ?api=local forces the local folders; the ?api parameter is passed on to the apps
 *
 * Opened apps stay loaded in hidden frames, so switching tabs keeps their state.
 * One theme mode for all (light, dark, system): a click on the theme button inside an app reaches the shell
 * through the storage event, and the shell hands the mode to the other apps' keys (same origin only; cross-origin frames keep their own).
 */

type AppId = 'etfs' | 'stocks';
type App = { id: AppId; repo: string; themeKey: string };

const APPS: App[] = [
  { id: 'etfs', repo: 'ETFs', themeKey: 'etf-hub-theme' },
  { id: 'stocks', repo: 'Stocks', themeKey: 'stocks-theme' },
];
const TAB_KEY = 'investments-tab';
const THEME_KEY = 'investments-theme';
const GITHUB_PAGES_ORIGIN = 'https://daggerok.github.io/';

function byId(id: string): any {
  const el = document.getElementById(id);
  if (!el) throw new Error(`#${id} is missing in index.html`);
  return el;
}

function lsGet(key: string): string | null {
  try { return localStorage.getItem(key); } catch { return null; }
}

function lsSet(key: string, value: string): void {
  try { localStorage.setItem(key, value); } catch { /* quota, private mode or blocked storage */ }
}

function resolveApiMode(): 'remote' | 'local' {
  const forced = new URLSearchParams(location.search).get('api');
  if (forced === 'remote' || forced === 'local') return forced;
  return /(^|\.)github\.io$/i.test(location.hostname) ? 'remote' : 'local';
}

const API_MODE = resolveApiMode();
const API_PARAM = new URLSearchParams(location.search).get('api');

function appUrl(app: App): string {
  const search = API_PARAM ? `?api=${encodeURIComponent(API_PARAM)}` : '';
  return API_MODE === 'remote' ? `${GITHUB_PAGES_ORIGIN}${app.repo}/${search}` : `./${app.repo}/${search}`;
}

const el = {
  tabs: byId('app-tabs'),
  openApp: byId('open-app'),
  apiMode: byId('api-mode'),
  frames: Object.fromEntries(APPS.map(app => [app.id, byId(`frame-${app.id}`)])),
  buttons: Object.fromEntries(APPS.map(app => [app.id, byId(`tab-${app.id}`)])),
};

if (API_PARAM) {
  el.apiMode.textContent = API_MODE === 'remote' ? 'remote (github.io)' : 'local';
  el.apiMode.hidden = false;
}

// ---------------------------------------------------------------------------
// Theme: one mode for all. A click on the button inside an app saves the mode under that app's key; the storage event
// reaches the shell, which keeps the mode and writes it under the other apps' keys; a loaded app hears the storage event
// of its own key and follows (theme block of the apps). Nobody writes in answer to an event of its own value: no loop
// ---------------------------------------------------------------------------

function systemQuery(): MediaQueryList | null {
  try { return window.matchMedia('(prefers-color-scheme: dark)'); } catch { return null; }
}
const darkQuery = systemQuery();
let shellMode = startThemeMode(lsGet(THEME_KEY), APPS.map(app => lsGet(app.themeKey)));

function applyShellTheme(): void {
  const dark = isDarkTheme(shellMode, darkQuery ? darkQuery.matches : false);
  const root = document.documentElement;
  root.classList.toggle('dark', dark);
  root.dataset.themeMode = shellMode;
  root.style.backgroundColor = dark ? '#0f172a' : '#f8fafc';
  root.style.colorScheme = dark ? 'dark' : 'light';
}

function setShellMode(mode: string): void {
  shellMode = mode;
  if (lsGet(THEME_KEY) !== mode) lsSet(THEME_KEY, mode);
  for (const app of APPS) if (lsGet(app.themeKey) !== mode) lsSet(app.themeKey, mode);
  applyShellTheme();
}

window.addEventListener('storage', event => {
  const app = APPS.find(candidate => candidate.themeKey === event.key);
  if (!app || !isThemeMode(event.newValue) || event.newValue === shellMode) return;
  setShellMode(String(event.newValue));
});
if (darkQuery) darkQuery.addEventListener('change', applyShellTheme);
setShellMode(shellMode);

// ---------------------------------------------------------------------------
// Tabs
// ---------------------------------------------------------------------------

function isAppId(value: string | null): value is AppId {
  return APPS.some(app => app.id === value);
}

let activeId: AppId | null = null;

function activate(id: AppId, sub = ''): void {
  const app = APPS.find(candidate => candidate.id === id) || APPS[0];
  activeId = app.id;
  lsSet(TAB_KEY, app.id);
  const frame = el.frames[app.id];
  // first open, or an open app gets the new address as a hash change of its own page (Stocks listens to hashchange);
  // the theme needs nothing here: setShellMode already wrote the mode under every app's key
  if (!frame.getAttribute('src') || sub) frame.setAttribute('src', frameUrl(appUrl(app), sub));
  for (const other of APPS) {
    const selected = other.id === app.id;
    el.frames[other.id].hidden = !selected;
    el.buttons[other.id].setAttribute('aria-selected', String(selected));
    el.buttons[other.id].tabIndex = selected ? 0 : -1;
  }
  el.openApp.href = new URL(appUrl(app), location.href).href;
  document.title = `${el.buttons[app.id].textContent} - Investments`;
}

function fromHash(): AppId | null {
  const id = parseRoute(location.hash).id;
  return isAppId(id) ? id : null;
}

el.tabs.addEventListener('click', (event: any) => {
  const button = event.target.closest('[data-app]');
  if (button && isAppId(button.dataset.app)) location.hash = button.dataset.app;
});

el.tabs.addEventListener('keydown', (event: any) => {
  if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
  const index = APPS.findIndex(app => app.id === activeId);
  const next = APPS[(index + (event.key === 'ArrowRight' ? 1 : APPS.length - 1)) % APPS.length];
  location.hash = next.id;
  el.buttons[next.id].focus();
  event.preventDefault();
});

window.addEventListener('hashchange', () => {
  const id = fromHash();
  const sub = parseRoute(location.hash).sub;
  if (id && (id !== activeId || sub)) activate(id, sub);
});

const saved = lsGet(TAB_KEY);
activate(fromHash() || (isAppId(saved) ? saved : 'etfs'), parseRoute(location.hash).sub);
// the address names the shown tab from the start, so Back after the first tab click has something to return to
if (!fromHash()) history.replaceState(history.state, '', `#${activeId}`);
