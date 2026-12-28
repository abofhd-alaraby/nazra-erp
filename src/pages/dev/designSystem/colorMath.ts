/** Colour maths for the design-system colour editor. Pure functions, no
 *  colours of their own: every value comes from a token or the seed colour. */

export interface Hsl {
  h: number;
  s: number;
  l: number;
}

export function hslToRgb({ h, s, l }: Hsl): [number, number, number] {
  const hue = ((h % 360) + 360) % 360 / 360;
  const sat = s / 100;
  const lig = l / 100;
  if (sat === 0) {
    const v = Math.round(lig * 255);
    return [v, v, v];
  }
  const q = lig < 0.5 ? lig * (1 + sat) : lig + sat - lig * sat;
  const p = 2 * lig - q;
  const channel = (t: number) => {
    let tt = t;
    if (tt < 0) tt += 1;
    if (tt > 1) tt -= 1;
    if (tt < 1 / 6) return p + (q - p) * 6 * tt;
    if (tt < 1 / 2) return q;
    if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6;
    return p;
  };
  return [
    Math.round(channel(hue + 1 / 3) * 255),
    Math.round(channel(hue) * 255),
    Math.round(channel(hue - 1 / 3) * 255),
  ];
}

const toHexPart = (value: number) => Math.max(0, Math.min(255, Math.round(value))).toString(16).padStart(2, "0");

/** The colour the seed produces, as the code the user copies. */
export function hslToHex(hsl: Hsl): string {
  const [r, g, b] = hslToRgb(hsl);
  return `#${toHexPart(r)}${toHexPart(g)}${toHexPart(b)}`.toUpperCase();
}

export function hexToHsl(hex: string): Hsl | null {
  const match = /^#?([0-9a-f]{6})$/i.exec(hex.trim());
  if (!match) return null;
  const n = parseInt(match[1], 16);
  const r = ((n >> 16) & 255) / 255;
  const g = ((n >> 8) & 255) / 255;
  const b = (n & 255) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return { h: 0, s: 0, l: Math.round(l * 100) };
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  let h: number;
  if (max === r) h = ((g - b) / d + (g < b ? 6 : 0)) / 6;
  else if (max === g) h = ((b - r) / d + 2) / 6;
  else h = ((r - g) / d + 4) / 6;
  return { h: Math.round(h * 360), s: Math.round(s * 100), l: Math.round(l * 100) };
}

/** "217 91% 50%" → { h: 217, s: 91, l: 50 }. */
export function parseTriplet(triplet: string): Hsl {
  const [h, s, l] = triplet.trim().split(/\s+/);
  return { h: Number(h), s: Number(s.replace("%", "")), l: Number(l.replace("%", "")) };
}

export function hslVar(name: string): string {
  return `hsl(var(${name}))`;
}

/**
 * WCAG 2.1 relative luminance of a #rrggbb colour. The same arithmetic as
 * nazra_hex_luminance() in the appearance migration: sRGB channel / 255, the
 * 0.03928 knee, 0.2126/0.7152/0.0722.
 */
export function hexLuminance(hex: string): number {
  const match = /^#?([0-9a-f]{6})$/i.exec(hex.trim());
  if (!match) return 0;
  const n = parseInt(match[1], 16);
  const channel = (value: number) => {
    const c = value / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return (
    0.2126 * channel((n >> 16) & 255) + 0.7152 * channel((n >> 8) & 255) + 0.0722 * channel(n & 255)
  );
}

/** WCAG 2.1 contrast ratio between two #rrggbb colours — nazra_contrast(). */
export function contrastRatio(a: string, b: string): number {
  const la = hexLuminance(a);
  const lb = hexLuminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

/**
 * The nearest darker shade of the same hue and saturation that clears the
 * white-text gate the migration enforces.
 *
 * A refusal has to come with a way out: the editor shows the shade and its
 * ratio, so nobody has to guess how much darker "darker" is. Lightness steps by
 * 1%, so this returns the closest passing colour rather than jumping to the far
 * end of the scale. It never widens the gate: the ratio it measures with is the
 * same one nazra_contrast() measures at publish.
 */
export function nearestReadable(seed: Hsl, background = "#FFFFFF", min = 4.5): Hsl | null {
  for (let lightness = Math.min(100, seed.l) - 1; lightness >= 0; lightness -= 1) {
    const candidate: Hsl = { h: seed.h, s: seed.s, l: lightness };
    if (contrastRatio(hslToHex(candidate), background) >= min) return candidate;
  }
  return null;
}
