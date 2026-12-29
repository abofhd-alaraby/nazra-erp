/** WCAG contrast maths for the appearance screen. Pure functions, no colours
 *  of their own: every value comes from the palette or the chosen primary. */

function channel(value: number): number {
  const c = value / 255;
  return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

export function hexToRgb(hex: string): [number, number, number] | null {
  const match = /^#?([0-9a-f]{6})$/i.exec(hex.trim());
  if (!match) return null;
  const n = parseInt(match[1], 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

export function luminance(hex: string): number {
  const rgb = hexToRgb(hex);
  if (!rgb) return 0;
  const [r, g, b] = rgb.map(channel);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function contrastRatio(a: string, b: string): number {
  const la = luminance(a);
  const lb = luminance(b);
  const hi = Math.max(la, lb);
  const lo = Math.min(la, lb);
  return Math.round(((hi + 0.05) / (lo + 0.05)) * 100) / 100;
}

export const AA_NORMAL = 4.5;
export const AA_LARGE = 3;

export function grade(ratio: number): "aa" | "large" | "fail" {
  if (ratio >= AA_NORMAL) return "aa";
  if (ratio >= AA_LARGE) return "large";
  return "fail";
}

function toHex(r: number, g: number, b: number): string {
  return (
    "#" +
    [r, g, b]
      .map((v) =>
        Math.max(0, Math.min(255, Math.round(v)))
          .toString(16)
          .padStart(2, "0"),
      )
      .join("")
      .toUpperCase()
  );
}

/** amount > 0 lightens toward white, amount < 0 darkens toward black. */
export function shade(hex: string, amount: number): string {
  const rgb = hexToRgb(hex);
  if (!rgb) return hex;
  const target = amount >= 0 ? 255 : 0;
  const weight = Math.abs(amount);
  return toHex(
    rgb[0] + (target - rgb[0]) * weight,
    rgb[1] + (target - rgb[1]) * weight,
    rgb[2] + (target - rgb[2]) * weight,
  );
}

export function mixHex(a: string, b: string, weight: number): string {
  const rgbA = hexToRgb(a);
  const rgbB = hexToRgb(b);
  if (!rgbA || !rgbB) return a;
  return toHex(
    rgbA[0] + (rgbB[0] - rgbA[0]) * weight,
    rgbA[1] + (rgbB[1] - rgbA[1]) * weight,
    rgbA[2] + (rgbB[2] - rgbA[2]) * weight,
  );
}

/** Six steps under the primary: two tints, the colour, three shades. */
export function ramp(hex: string): string[] {
  return [
    shade(hex, 0.82),
    shade(hex, 0.6),
    shade(hex, 0.34),
    hex,
    shade(hex, -0.24),
    shade(hex, -0.46),
  ];
}

/** The nearest darker step of the same colour that clears the target ratio. */
export function nearestAcceptable(
  hex: string,
  against: string,
  target = AA_NORMAL,
): string {
  let candidate = hex;
  for (let step = 1; step <= 40; step += 1) {
    candidate = shade(hex, -step * 0.02);
    if (contrastRatio(candidate, against) >= target) return candidate;
  }
  return candidate;
}
