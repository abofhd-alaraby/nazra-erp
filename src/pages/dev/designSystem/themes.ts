/**
 * The company themes — a set of values inside the one design system.
 *
 * A theme is not a screen and not a second design system: it is a value set for
 * the same tokens. Choosing one moves the brand colour, the neutral ramp, the
 * mode, the font family and the radius together, and touches nothing about the
 * layout — row heights, paddings and gaps keep the numbers the shape section
 * owns.
 *
 * Every colour a theme introduces is measured here, with the same arithmetic
 * the appearance migration uses at publish: text on the page background at
 * 4.5:1, the white the design draws on the brand colour at 4.5:1, and the
 * control border at 3:1. A theme that fails a pair is not offered.
 *
 * A new theme has to define all six, or it is not a theme:
 *
 *   brand colour · neutral ramp · mode · font family · radius · control border
 *
 * The control border is on that list on purpose. A theme that inherits the
 * value it replaces inherits that value's defect: --border-strong measures
 * 2.4:1 in every ramp, so a theme that says nothing about its control edge
 * ships an edge nobody can see. The values are not decoration — they are the
 * reason the theme can be offered at all.
 */
import { neutralRamps, type RampKey } from "@/ui/tokens/neutralRamps";
import { contrastRatio, hexToHsl, hslToHex, parseTriplet } from "./colorMath";

export type ThemeMode = "light" | "dark" | "hc";

export interface ThemeValues {
  key: string;
  name: string;
  note: string;
  /** The brand colour, drawn with white text on buttons and the active tab. */
  primary: string;
  ramp: RampKey;
  mode: ThemeMode;
  fontFamily: string;
  radius: number;
  /**
   * The border of an input or a button. The live token behind it
   * (--border-strong) measures 2.4:1 against the page in every ramp, under the
   * 3:1 a control boundary needs, so each theme carries the nearest shade of it
   * that clears 3:1. A theme that inherited the old value would ship a control
   * edge nobody can see.
   */
  controlBorder: string;
}

export const COMPANY_THEMES: ThemeValues[] = [
  {
    key: "nazra",
    name: "نظرة",
    note: "أزرق الشركة على محايد بارد — الوضع الافتراضي للشغل اليومي",
    primary: "#0B64F4",
    ramp: "slate",
    mode: "light",
    fontFamily: "Cairo",
    radius: 12,
    controlBorder: "#7E90A9",
  },
  {
    key: "ofoq",
    name: "أفق",
    note: "أخضر هادي — شاشات أطول وقت على الشاشة",
    primary: "#0F766E",
    ramp: "zinc",
    mode: "light",
    fontFamily: "IBM Plex Sans Arabic",
    radius: 10,
    controlBorder: "#8F8F99",
  },
  {
    key: "raml",
    name: "رمل",
    note: "دافئ وورقي — الفواتير والتقارير المطبوعة",
    primary: "#B45309",
    ramp: "stone",
    mode: "light",
    fontFamily: "Almarai",
    radius: 8,
    controlBorder: "#97908C",
  },
  {
    key: "layli",
    name: "ليلي",
    note: "داكن — الشغل بالليل وشاشات المخزن",
    // 6366F1 is the shade the drawing shows, but white on it measures 4.47 —
    // under the gate. This is the nearest darker shade of the same hue and
    // saturation that clears it.
    primary: "#5F62F1",
    ramp: "slate",
    mode: "dark",
    fontFamily: "Tajawal",
    radius: 14,
    controlBorder: "#55657C",
  },
];

export interface ContrastPair {
  label: string;
  foreground: string;
  background: string;
  ratio: number;
  min: number;
}

export interface ThemeContrast {
  pairs: ContrastPair[];
  passes: boolean;
}

const tripletToHex = (triplet: string) => hslToHex(parseTriplet(triplet));

/** The four pairs a theme has to clear, measured from the tokens it applies. */
export function themeContrast(theme: ThemeValues): ThemeContrast {
  const ramp = neutralRamps.find((item) => item.key === theme.ramp) ?? neutralRamps[0];
  const tokens = ramp.preview[theme.mode === "dark" ? "dark" : "light"];
  const background = tripletToHex(tokens["--background"]);
  const foreground = tripletToHex(tokens["--foreground"]);
  const muted = tripletToHex(tokens["--muted-foreground"]);
  const borderStrong = theme.controlBorder;

  const pairs: ContrastPair[] = [
    { label: "نص", foreground, background, ratio: contrastRatio(foreground, background), min: 4.5 },
    { label: "ثانوي", foreground: muted, background, ratio: contrastRatio(muted, background), min: 4.5 },
    { label: "لون", foreground: "#FFFFFF", background: theme.primary, ratio: contrastRatio("#FFFFFF", theme.primary), min: 4.5 },
    { label: "حدود", foreground: borderStrong, background, ratio: contrastRatio(borderStrong, background), min: 3 },
  ];

  return { pairs, passes: pairs.every((pair) => pair.ratio >= pair.min) };
}

/** The colour the editor's seed should hold after a theme is applied. */
export function themeSeed(theme: ThemeValues) {
  return hexToHsl(theme.primary) ?? { h: 217, s: 91, l: 50 };
}
