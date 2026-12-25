/**
 * Neutral ramps — palette data for the design-system colour editor (v13).
 *
 * The editor offers three documented neutral ramps (slate · zinc · stone) and
 * shows, under each bar, what each step is for. Choosing a ramp re-points the
 * preview's neutral tokens; it never touches the app or the database.
 *
 * This is a token source, so the literals live here (the design-tokens guard
 * exempts `src/ui/tokens/**`). No other module hard-codes these values.
 */

export type RampKey = "slate" | "zinc" | "stone";

export interface NeutralStep {
  /** What the step is for, in the user's words. */
  role: string;
  /** HSL triplet for the preview. */
  hsl: string;
  /** The same colour as a hex code, for the readout. */
  hex: string;
}

export interface NeutralRamp {
  key: RampKey;
  label: string;
  latin: string;
  steps: NeutralStep[];
  /** Token overrides the preview applies for this ramp, per preview mode. */
  preview: {
    light: Record<string, string>;
    dark: Record<string, string>;
  };
  /** Background / border readouts under the ramps. */
  readout: {
    light: { bg: string; border: string };
    dark: { bg: string; border: string };
  };
}

export const neutralRamps: NeutralRamp[] = [
  {
    key: "slate",
    label: "بارد",
    latin: "slate",
    steps: [
      { role: "نص", hsl: "222 47% 11%", hex: "#0F172A" },
      { role: "عنوان", hsl: "217 33% 17%", hex: "#1E293B" },
      { role: "نص ثانوي", hsl: "215 16% 47%", hex: "#64748B" },
      { role: "حدود", hsl: "213 27% 84%", hex: "#CBD5E1" },
      { role: "خلفية", hsl: "210 40% 98%", hex: "#F8FAFC" },
    ],
    preview: {
      light: {
        "--background": "210 40% 98%",
        "--muted": "210 40% 96.1%",
        "--border": "214 32% 91.4%",
        "--border-strong": "215 20% 65.1%",
        "--muted-foreground": "215 16% 46.9%",
        "--foreground": "222 47% 11.2%",
        "--surface-sunken": "210 40% 96.1%",
      },
      dark: {
        "--background": "222 47% 11.2%",
        "--card": "217 33% 17.5%",
        "--muted": "217 33% 17.5%",
        "--border": "215 25% 26.7%",
        "--border-strong": "215 19% 34.5%",
        "--muted-foreground": "215 20% 65.1%",
        "--foreground": "210 40% 98%",
        "--surface-sunken": "229 84% 4.9%",
      },
    },
    readout: {
      light: { bg: "#F8FAFC", border: "#E2E8F0" },
      dark: { bg: "#0F172A", border: "#334155" },
    },
  },
  {
    key: "zinc",
    label: "محايد",
    latin: "zinc",
    steps: [
      { role: "نص", hsl: "240 6% 10%", hex: "#18181B" },
      { role: "عنوان", hsl: "240 4% 16%", hex: "#27272A" },
      { role: "نص ثانوي", hsl: "240 5% 46%", hex: "#71717A" },
      { role: "حدود", hsl: "240 5% 84%", hex: "#D4D4D8" },
      { role: "خلفية", hsl: "0 0% 98%", hex: "#FAFAFA" },
    ],
    preview: {
      light: {
        "--background": "0 0% 98%",
        "--muted": "240 5% 95.9%",
        "--border": "240 6% 90%",
        "--border-strong": "240 5% 64.9%",
        "--muted-foreground": "240 4% 46.1%",
        "--foreground": "240 6% 10%",
        "--surface-sunken": "240 5% 95.9%",
      },
      dark: {
        "--background": "240 6% 10%",
        "--card": "240 4% 15.9%",
        "--muted": "240 4% 15.9%",
        "--border": "240 5% 26.1%",
        "--border-strong": "240 5% 33.9%",
        "--muted-foreground": "240 5% 64.9%",
        "--foreground": "0 0% 98%",
        "--surface-sunken": "240 10% 3.9%",
      },
    },
    readout: {
      light: { bg: "#FAFAFA", border: "#E4E4E7" },
      dark: { bg: "#18181B", border: "#3F3F46" },
    },
  },
  {
    key: "stone",
    label: "دافئ",
    latin: "stone",
    steps: [
      { role: "نص", hsl: "24 10% 10%", hex: "#1C1917" },
      { role: "عنوان", hsl: "20 6% 16%", hex: "#292524" },
      { role: "نص ثانوي", hsl: "25 5% 45%", hex: "#78716C" },
      { role: "حدود", hsl: "20 6% 83%", hex: "#D6D3D1" },
      { role: "خلفية", hsl: "60 9% 98%", hex: "#FAFAF9" },
    ],
    preview: {
      light: {
        "--background": "60 9% 97.8%",
        "--muted": "60 5% 95.9%",
        "--border": "20 6% 90%",
        "--border-strong": "24 5% 63.9%",
        "--muted-foreground": "25 5% 44.7%",
        "--foreground": "24 10% 10%",
        "--surface-sunken": "60 5% 95.9%",
      },
      dark: {
        "--background": "24 10% 10%",
        "--card": "12 6% 15.1%",
        "--muted": "12 6% 15.1%",
        "--border": "30 6% 25.1%",
        "--border-strong": "33 5% 32.4%",
        "--muted-foreground": "24 5% 63.9%",
        "--foreground": "60 9% 97.8%",
        "--surface-sunken": "20 14% 4.1%",
      },
    },
    readout: {
      light: { bg: "#FAFAF9", border: "#E7E5E4" },
      dark: { bg: "#1C1917", border: "#44403C" },
    },
  },
];

export function rampByKey(key: RampKey): NeutralRamp {
  return neutralRamps.find((ramp) => ramp.key === key) ?? neutralRamps[0];
}
