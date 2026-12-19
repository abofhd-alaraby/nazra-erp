/**
 * Brand colour overrides — the token-level replacement for the old inline writer.
 *
 * The design system owns `--primary` / `--accent` in `src/styles.css`, one value
 * per theme layer (`:root`, `.dark`, `[data-theme="high-contrast"]`).
 *
 * Until now `themeManager.applyTheme()` wrote the colour straight onto
 * `document.documentElement.style`, and an inline custom property beats every
 * stylesheet. So the token values never rendered: the primary colour was frozen
 * at one fixed blue on every screen and in every theme, and switching to dark or
 * high-contrast could not change it.
 *
 * This module keeps a chosen brand colour without that side effect: the colour
 * becomes one `<style id="user-brand-tokens">` element holding a rule per theme
 * layer, derived from the same colour. The theme still owns the contrast step
 * (dark is a step lighter, high-contrast is deeper and fully saturated), so the
 * brand survives a theme switch and the theme still works.
 *
 * Out of scope on purpose: `--ring`, `--chart-*`, `--sidebar-*` keep the theme
 * palette. Whether one brand colour should drag the focus ring and the charts
 * with it is an open decision (design-system audit, conflict 7), not something
 * this override should settle silently.
 */

const STYLE_ID = "user-brand-tokens";

export interface BrandColors {
  primary?: string | null;
  accent?: string | null;
}

export interface Hsl {
  h: number;
  s: number;
  l: number;
}

/**
 * The two colours the old always-on writer used, as HSL. A stored preference
 * equal to one of these means the user never picked a colour — it is the value
 * the app wrote by itself — so the theme keeps the token instead of pinning it.
 * (Kept as HSL on purpose: this file must not hold a colour literal.)
 */
export const LEGACY_DEFAULT_COLORS = {
  primary: { h: 221, s: 83, l: 53 },
  accent: { h: 258, s: 90, l: 66 },
} as const;

/**
 * Convert `#rrggbb` (with or without `#`) to HSL.
 *
 * Unparsable input keeps the value this function has always returned, so the
 * contract callers already depend on does not change. Callers that need to tell
 * "a colour" from "not a colour" use `explicitColor`, which validates first.
 */
export function hexToHsl(hex: string): Hsl {
  const result = /^#?([a-f\d]{2})([a-f\d]{2})([a-f\d]{2})$/i.exec(hex.trim());
  if (!result) return { h: 222, s: 47, l: 51 };

  const r = parseInt(result[1], 16) / 255;
  const g = parseInt(result[2], 16) / 255;
  const b = parseInt(result[3], 16) / 255;

  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  let h = 0;
  let s = 0;

  if (max !== min) {
    const d = max - min;
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
    switch (max) {
      case r:
        h = ((g - b) / d + (g < b ? 6 : 0)) / 6;
        break;
      case g:
        h = ((b - r) / d + 2) / 6;
        break;
      default:
        h = ((r - g) / d + 4) / 6;
        break;
    }
  }

  return { h: Math.round(h * 360), s: Math.round(s * 100), l: Math.round(l * 100) };
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

/** `h s% l%` — the triplet format every token in styles.css uses. */
function triplet(h: number, s: number, l: number): string {
  return `${Math.round(h)} ${clamp(Math.round(s), 0, 100)}% ${clamp(Math.round(l), 0, 100)}%`;
}

/** Same colour within rounding: the stored value is a hex, the legacy value an HSL triplet. */
function isLegacyDefault(hsl: Hsl, legacy: Hsl): boolean {
  return Math.abs(hsl.h - legacy.h) <= 1 && Math.abs(hsl.s - legacy.s) <= 2 && Math.abs(hsl.l - legacy.l) <= 2;
}

/**
 * A colour counts as chosen only when it parses and is not the value the app
 * used to write by itself. Anything else returns null: "let the theme decide".
 */
export function explicitColor(value: string | null | undefined, legacyDefault: Hsl): Hsl | null {
  if (!value || typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!/^#?[0-9a-f]{6}$/i.test(trimmed)) return null;
  const hsl = hexToHsl(trimmed);
  if (isLegacyDefault(hsl, legacyDefault)) return null;
  return hsl;
}

interface RoleSteps {
  /** The fill (`--primary` / `--accent`). */
  base: Hsl;
  /** Text on the fill. */
  foreground: string;
  /** Text role, only for `--primary-text`. */
  text?: string;
  /** Tinted surface, only for `--primary-soft`. */
  soft?: string;
}

/**
 * The three theme layers, mirroring the steps styles.css already takes:
 * light = as chosen, dark = one step lighter, high-contrast = deeper and fully
 * saturated on white.
 */
function stepsFor(hsl: Hsl): { light: RoleSteps; dark: RoleSteps; highContrast: RoleSteps } {
  const lightFg = hsl.l > 65 ? triplet(hsl.h, hsl.s, 10) : triplet(0, 0, 100);
  const darkL = clamp(hsl.l + 10, 20, 78);
  const darkFg = darkL >= 60 ? triplet(222, 47, 11) : triplet(0, 0, 100);
  const hcS = Math.max(hsl.s, 90);

  return {
    light: {
      base: hsl,
      foreground: lightFg,
      text: triplet(hsl.h, hsl.s, hsl.l - 10),
      soft: triplet(hsl.h, hsl.s, 96),
    },
    dark: {
      base: { h: hsl.h, s: hsl.s, l: darkL },
      foreground: darkFg,
      text: triplet(hsl.h, hsl.s, Math.min(darkL + 16, 88)),
      soft: triplet(hsl.h, Math.round(hsl.s * 0.55), 22),
    },
    highContrast: {
      base: { h: hsl.h, s: hcS, l: 30 },
      foreground: triplet(0, 0, 100),
      text: triplet(hsl.h, hcS, 24),
      soft: triplet(hsl.h, hcS, 92),
    },
  };
}

function declarations(prefix: "--primary" | "--accent", steps: RoleSteps): string {
  const parts = [
    `${prefix}: ${triplet(steps.base.h, steps.base.s, steps.base.l)};`,
    `${prefix}-foreground: ${steps.foreground};`,
  ];
  if (steps.text) parts.push(`${prefix}-text: ${steps.text};`);
  if (steps.soft) parts.push(`${prefix}-soft: ${steps.soft};`);
  return parts.join(" ");
}

const LIGHT_SELECTOR = ':root:not(.dark):not([data-theme="high-contrast"])';
const DARK_SELECTOR = ':root.dark';
const HC_SELECTOR = ':root[data-theme="high-contrast"]';

/**
 * The stylesheet body for a set of brand colours. Pure, so it can be asserted
 * in tests without a DOM.
 */
export function buildBrandTokenCss(colors: BrandColors): string {
  const primary = explicitColor(colors.primary, LEGACY_DEFAULT_COLORS.primary);
  const accent = explicitColor(colors.accent, LEGACY_DEFAULT_COLORS.accent);
  if (!primary && !accent) return "";

  const rule = (selector: string, layer: "light" | "dark" | "highContrast") => {
    const body: string[] = [];
    if (primary) body.push(declarations("--primary", stepsFor(primary)[layer]));
    if (accent) body.push(declarations("--accent", stepsFor(accent)[layer]));
    return `${selector} { ${body.join(" ")} }`;
  };

  return [
    "/* user brand colours — token override, one layer per theme */",
    rule(LIGHT_SELECTOR, "light"),
    rule(DARK_SELECTOR, "dark"),
    rule(HC_SELECTOR, "highContrast"),
  ].join("\n");
}

/** Remove the override so the tokens in styles.css are the only source again. */
export function clearBrandTokens(doc: Document = document): void {
  doc.getElementById(STYLE_ID)?.remove();
}

/**
 * Write (or clear) the brand override. Never touches an element's inline style:
 * a `<style>` element keeps the cascade intact, so the theme layers still win
 * wherever the user has not chosen a colour.
 */
export function applyBrandTokens(colors: BrandColors, doc: Document = document): void {
  const css = buildBrandTokenCss(colors);
  const existing = doc.getElementById(STYLE_ID) as HTMLStyleElement | null;

  if (css === "") {
    existing?.remove();
    return;
  }

  if (existing) {
    if (existing.textContent !== css) existing.textContent = css;
    return;
  }

  const style = doc.createElement("style");
  style.id = STYLE_ID;
  style.textContent = css;
  doc.head.appendChild(style);
}

export const BRAND_TOKENS_STYLE_ID = STYLE_ID;
