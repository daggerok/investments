/// <reference lib="esnext" />
// Pattern theme-toggle (agentic .claude/docs/patterns/theme-toggle): the shell keeps one mode for its apps
export const isThemeMode = (value: unknown): boolean => value === 'light' || value === 'dark' || value === 'system';
export const isDarkTheme = (mode: string, systemDark: boolean): boolean => (mode === 'system' ? systemDark : mode === 'dark');
/** the first valid mode of the shell's own key and its apps' keys, else system */
export const firstThemeMode = (values: Array<string | null>): string => {
  for (const value of values) if (isThemeMode(value)) return String(value);
  return 'system';
};
