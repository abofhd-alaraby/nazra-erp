/**
 * Concrete colors for documents that render with no app stylesheet: the
 * boot-failure page and the browser `theme-color` meta tag. CSS variables
 * cannot be resolved there, so the values live here — beside the other
 * tokens, in one place — instead of as raw literals in feature code.
 *
 * These are the light-theme values from `src/styles.css`. When the light
 * palette changes, change it here too.
 */
export const STANDALONE_COLORS = {
  background: "#fafafa",
  surface: "#ffffff",
  text: "#111111",
  mutedText: "#4b5563",
  border: "#d1d5db",
  brand: "#3b82f6",
} as const;

export type StandaloneColors = typeof STANDALONE_COLORS;
