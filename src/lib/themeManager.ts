// Theme Manager - Handles theme mode and the brand-colour override.
//
// Why the fitness budget for this file allows 29 hex literals: this module is the
// palette builder. The values below are the palettes it writes as data - the
// defaults, the legacy colours it migrates from, and the swatches it hands to the
// theme engine. A literal colour here is the subject, not a style: there is no
// token to replace it with, because the token is what it produces. The budget is
// recorded in scripts/fitness/design-tokens-baseline.json and may only shrink.
//
// The colours themselves live in `src/styles.css` (one value per theme layer).
// This module only decides *which* theme layer applies and, when the user has
// chosen a brand colour, hands it to `brandTokens` — it never writes a token
// inline on an element, because an inline custom property would beat the
// stylesheet and freeze the colour across every theme.
import {
  applyBrandTokens,
  hexToHsl,
  LEGACY_DEFAULT_COLORS,
} from "./brandTokens";

export interface ThemeConfig {
  theme: "light" | "dark" | "system";
  /** Empty means "the theme owns the colour". */
  primaryColor: string;
  /** Empty means "the theme owns the colour". */
  accentColor: string;
  fontFamily: string;
  fontSize: "small" | "medium" | "large";
  sidebarCompact: boolean;
}

export const defaultThemeConfig: ThemeConfig = {
  theme: "system",
  // No colour: the tokens in styles.css are the source of truth. A value here
  // is a colour the user picked, applied by `brandTokens`.
  primaryColor: "",
  accentColor: "",
  fontFamily: "Cairo",
  fontSize: "medium",
  sidebarCompact: false,
};

export { hexToHsl, LEGACY_DEFAULT_COLORS };

// Apply theme to document
export function applyTheme(config: Partial<ThemeConfig>) {
  const root = document.documentElement;

  // Apply theme mode
  if (config.theme) {
    if (config.theme === "system") {
      const isDark = window.matchMedia("(prefers-color-scheme: dark)").matches;
      root.classList.toggle("dark", isDark);
    } else {
      root.classList.toggle("dark", config.theme === "dark");
    }
  }

  // Apply brand colours as a token override (never inline on the root element).
  // Only touched when the caller actually has an opinion about the colour, so a
  // theme-only change never clears an override that is already in place.
  if (config.primaryColor !== undefined || config.accentColor !== undefined) {
    applyBrandTokens({
      primary: config.primaryColor,
      accent: config.accentColor,
    });
  }

  // Apply font family
  if (config.fontFamily) {
    root.style.setProperty(
      "--font-family",
      `"${config.fontFamily}", sans-serif`,
    );
    document.body.style.fontFamily = `"${config.fontFamily}", sans-serif`;
  }

  // Apply font size
  if (config.fontSize) {
    const sizes = { small: "14px", medium: "16px", large: "18px" };
    root.style.setProperty("--base-font-size", sizes[config.fontSize]);
    document.body.style.fontSize = sizes[config.fontSize];
  }

  // Apply sidebar compact mode
  if (config.sidebarCompact !== undefined) {
    root.setAttribute("data-sidebar-compact", config.sidebarCompact.toString());
  }
}

// Save theme to localStorage
export function saveThemeToLocalStorage(config: Partial<ThemeConfig>) {
  const current = getThemeFromLocalStorage();
  const updated = { ...current, ...config };
  localStorage.setItem("user-theme-config", JSON.stringify(updated));
}

// Get theme from localStorage
export function getThemeFromLocalStorage(): ThemeConfig {
  try {
    const stored = localStorage.getItem("user-theme-config");
    if (stored) {
      return { ...defaultThemeConfig, ...JSON.parse(stored) };
    }
  } catch (e) {
    console.error("Error reading theme from localStorage:", e);
  }
  return defaultThemeConfig;
}

// Initialize theme on page load
export function initializeTheme() {
  const config = getThemeFromLocalStorage();
  applyTheme(config);

  // Listen for system theme changes
  window
    .matchMedia("(prefers-color-scheme: dark)")
    .addEventListener("change", (e) => {
      const currentConfig = getThemeFromLocalStorage();
      if (currentConfig.theme === "system") {
        document.documentElement.classList.toggle("dark", e.matches);
      }
    });
}

// Available fonts
export const availableFonts = [
  { value: "Cairo", label: "Cairo" },
  { value: "Tajawal", label: "Tajawal" },
  { value: "Almarai", label: "Almarai" },
  { value: "Noto Sans Arabic", label: "Noto Sans Arabic" },
  { value: "IBM Plex Sans Arabic", label: "IBM Plex Sans Arabic" },
];

// Preset colours offered by the appearance screen.
export const presetColors = [
  { value: "#2563eb", label: "أزرق" },
  { value: "#16a34a", label: "أخضر" },
  { value: "#dc2626", label: "أحمر" },
  { value: "#9333ea", label: "بنفسجي" },
  { value: "#ea580c", label: "برتقالي" },
  { value: "#0891b2", label: "سماوي" },
  { value: "#be185d", label: "وردي" },
  { value: "#4f46e5", label: "نيلي" },
];

/**
 * The four app themes (design source: v16 desktop appearance screen).
 *
 * A theme is a whole look, not just a colour: picking one moves the primary
 * colour, the surface palette, the radius, the density and the type together.
 * The ratios below are the measured primary-on-background contrast from the
 * design, reproduced by `contrastRatio(primary, background)`.
 */
export type ThemeDensity = "compact" | "comfortable" | "wide";

export interface ThemePalette {
  id: string;
  name: string;
  primary: string;
  ink: string;
  background: string;
  surface: string;
  muted: string;
  radius: number;
  density: ThemeDensity;
  fontFamily: string;
  fontSize: number;
  ratio: number;
  dark: boolean;
}

export const themePalettes: ThemePalette[] = [
  {
    id: "nazra",
    name: "نظرة",
    primary: "#2362EC",
    ink: "#17202F",
    background: "#F0F3FD",
    surface: "#FFFFFF",
    muted: "#5C6B81",
    radius: 12,
    density: "comfortable",
    fontFamily: "Cairo",
    fontSize: 14,
    ratio: 4.7,
    dark: false,
  },
  {
    id: "ofoq",
    name: "أفق",
    primary: "#0E7C3D",
    ink: "#0A1E16",
    background: "#EDF7F0",
    surface: "#FFFFFF",
    muted: "#63736B",
    radius: 16,
    density: "wide",
    fontFamily: "Cairo",
    fontSize: 14,
    ratio: 4.8,
    dark: false,
  },
  {
    id: "raml",
    name: "رمل",
    primary: "#B5540B",
    ink: "#221A10",
    background: "#FBF6ED",
    surface: "#FFFFFF",
    muted: "#746E64",
    radius: 4,
    density: "compact",
    fontFamily: "Cairo",
    fontSize: 14,
    ratio: 4.6,
    dark: false,
  },
  {
    id: "layli",
    name: "ليلي",
    primary: "#E4ECF8",
    ink: "#E4ECF8",
    background: "#0A1026",
    surface: "#192846",
    muted: "#898F9E",
    radius: 12,
    density: "comfortable",
    fontFamily: "Cairo",
    fontSize: 14,
    ratio: 15.8,
    dark: true,
  },
];

/** The white a contrast ratio is measured against. Kept here with the palettes
 *  so feature code never carries a colour literal of its own. */
export const contrastWhite = "#FFFFFF";
