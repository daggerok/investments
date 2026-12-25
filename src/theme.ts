/// <reference lib="esnext" />
// Pattern theme-toggle (agentic .claude/docs/patterns/theme-toggle): the shell keeps one mode for its apps
export const isThemeMode = (value: unknown): boolean => value === 'light' || value === 'dark' || value === 'system';
export const isDarkTheme = (mode: string, systemDark: boolean): boolean => (mode === 'system' ? systemDark : mode === 'dark');
/** the first valid mode of the shell's own key and its apps' keys, else system */
export const firstThemeMode = (values: Array<string | null>): string => {
  for (const value of values) if (isThemeMode(value)) return String(value);
  return 'system';
};
/**
 * the mode the shell opens with. The shell writes one mode under its own key and every app's key, so an app key that
 * differs from the shell's was chosen in that app while the shell was closed; else the shell's own, else system
 */
export const startThemeMode = (shell: string | null, apps: Array<string | null>): string => {
  const changed = apps.find((value) => isThemeMode(value) && value !== shell);
  return changed ? String(changed) : firstThemeMode([shell, ...apps]);
};
