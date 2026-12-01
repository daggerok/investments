/// <reference lib="esnext" />
// The shell's address (owner 2026-12-01: the accounts viewer opens a ticker's fundamentals "from our investments gh
// page"): #stocks or #etfs picks the tab, and what follows a slash is the address handed to that app, so
// #stocks/ticker=AAPL opens the Stocks tab on the AAPL ticker page (Stocks reads #ticker=<T> and its changes)
export type Route = { id: string; sub: string };

/** the tab and the app's own address from the shell's hash ("#stocks/ticker=AAPL" -> stocks, "ticker=AAPL") */
export function parseRoute(hash: string): Route {
  const raw = hash.replace(/^#/, '');
  const slash = raw.indexOf('/');
  const id = (slash < 0 ? raw : raw.slice(0, slash)).toLowerCase();
  return { id, sub: slash < 0 ? '' : raw.slice(slash + 1) };
}

/** the frame's address: the app's page with the sub address as its hash */
export const frameUrl = (base: string, sub: string): string => (sub ? `${base}#${sub}` : base);
