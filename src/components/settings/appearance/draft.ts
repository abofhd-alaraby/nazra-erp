import { themePalettes, type ThemeDensity, type ThemePalette } from '@/lib/themeManager';

export interface AppearanceDraft {
  paletteId: string;
  mode: 'light' | 'dark' | 'system';
  primary: string;
  accent: string;
  fontFamily: string;
  baseSize: number;
  lineHeight: number;
  radius: number;
  density: ThemeDensity;
  printScale: number;
  sidebarCompact: boolean;
}

export interface AppearancePrefs {
  theme?: string | null;
  primary_color?: string | null;
  accent_color?: string | null;
  font_family?: string | null;
  font_size?: string | null;
  sidebar_compact?: boolean | null;
}

type Extras = Pick<AppearanceDraft, 'paletteId' | 'radius' | 'density' | 'printScale' | 'lineHeight'>;

export const extrasKey = 'nazra.appearance.extras';

/** The type scale the counter walks. No free sizes. */
export const fontScale = [12, 14, 18, 20, 22, 25];

export const radiusSteps = [0, 4, 8, 12, 16, 20];

export const densityOptions: { value: ThemeDensity; label: string; hint: string }[] = [
  { value: 'compact', label: 'مضغوط', hint: 'صف 32' },
  { value: 'comfortable', label: 'مريح', hint: 'صف 40' },
  { value: 'wide', label: 'واسع', hint: 'صف 48' },
];

export function densityLabel(density: ThemeDensity): string {
  return densityOptions.find((option) => option.value === density)?.label ?? density;
}

export function sizeBucket(px: number): 'small' | 'medium' | 'large' {
  if (px <= 14) return 'small';
  if (px <= 18) return 'medium';
  return 'large';
}

export function bucketToSize(fontSize?: string | null): number {
  if (fontSize === 'small') return 14;
  if (fontSize === 'large') return 18;
  return 16;
}

export function readExtras(): Partial<Extras> {
  if (typeof window === 'undefined') return {};
  try {
    const raw = window.localStorage.getItem(extrasKey);
    return raw ? (JSON.parse(raw) as Partial<Extras>) : {};
  } catch {
    return {};
  }
}

export function writeExtras(draft: AppearanceDraft): void {
  if (typeof window === 'undefined') return;
  const extras: Extras = {
    paletteId: draft.paletteId,
    radius: draft.radius,
    density: draft.density,
    printScale: draft.printScale,
    lineHeight: draft.lineHeight,
  };
  window.localStorage.setItem(extrasKey, JSON.stringify(extras));
}

export function defaultDraft(prefs: AppearancePrefs): AppearanceDraft {
  const extras = readExtras();
  const stored = prefs.primary_color?.trim() || null;
  const matched = stored
    ? themePalettes.find((p) => p.primary.toLowerCase() === stored.toLowerCase())
    : undefined;
  const extraPalette = extras.paletteId
    ? themePalettes.find((p) => p.id === extras.paletteId)
    : undefined;
  // The stock app colour (#2563eb) matches no palette, so a screen nobody has
  // themed yet opens on the default theme rather than a half-applied one.
  const palette: ThemePalette = matched ?? extraPalette ?? themePalettes[0];
  const primary = stored && (matched || extraPalette) ? stored : palette.primary;
  return {
    paletteId: palette.id,
    mode: (prefs.theme as AppearanceDraft['mode']) ?? 'system',
    primary,
    accent: prefs.accent_color ?? themePalettes[0].primary,
    fontFamily: prefs.font_family ?? 'Cairo',
    baseSize: bucketToSize(prefs.font_size),
    lineHeight: extras.lineHeight ?? 1.6,
    radius: extras.radius ?? 12,
    density: extras.density ?? 'comfortable',
    printScale: extras.printScale ?? 100,
    sidebarCompact: prefs.sidebar_compact ?? false,
  };
}
