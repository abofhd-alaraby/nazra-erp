import {
  themePalettes,
  type ThemeDensity,
  type ThemePalette,
} from "@/lib/themeManager";

export const typeRoles = [
  { key: "page", label: "عنوان صفحة", base: 22 },
  { key: "section", label: "عنوان قسم", base: 18 },
  { key: "body", label: "نص", base: 14 },
  { key: "table", label: "جدول", base: 13 },
  { key: "button", label: "أزرار", base: 14 },
  { key: "hint", label: "تلميح", base: 11 },
] as const;

export type TypeRoleKey = (typeof typeRoles)[number]["key"];
export type RoleSizes = Record<TypeRoleKey, number>;

export interface RadiusRoles {
  table: number;
  button: number;
  card: number;
  dialog: number;
}

export interface AppearanceDraft {
  paletteId: string;
  mode: "light" | "dark" | "system";
  primary: string;
  accent: string;
  fontFamily: string;
  baseSize: number;
  headingWeight: number;
  roleSizes: RoleSizes;
  lineHeight: number;
  radius: number;
  radiusRoles: RadiusRoles;
  spacingUnit: number;
  cardPadding: number;
  tablePadding: number;
  gap: number;
  density: ThemeDensity;
  headerHeight: number;
  rowHeight: number;
  maxWidth: number;
  iconSize: number;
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

type Extras = Pick<
  AppearanceDraft,
  | "paletteId"
  | "radius"
  | "radiusRoles"
  | "density"
  | "printScale"
  | "lineHeight"
  | "spacingUnit"
  | "cardPadding"
  | "tablePadding"
  | "gap"
  | "headerHeight"
  | "rowHeight"
  | "maxWidth"
  | "iconSize"
  | "headingWeight"
  | "roleSizes"
>;

export const extrasKey = "nazra.appearance.extras";

/** The type scale the counter walks. No free sizes. */
export const fontScale = [12, 14, 18, 20, 22, 25];

export const radiusSteps = [0, 4, 8, 12, 16, 20];

export const densityOptions: {
  value: ThemeDensity;
  label: string;
  hint: string;
}[] = [
  { value: "compact", label: "مضغوط", hint: "صف 32" },
  { value: "comfortable", label: "متوسط", hint: "صف 40" },
  { value: "wide", label: "مريح", hint: "صف 44" },
];

export const weightOptions = [
  { value: 400, label: "عادي 400" },
  { value: 600, label: "متوسط 600" },
  { value: 700, label: "عريض 700" },
];

export const maxWidthOptions = [1280, 1440, 1600];

/** Arabic names for the draft fields, used by the unsaved-changes list. */
export const fieldLabels: Record<string, string> = {
  paletteId: "الثيم المختار",
  mode: "الوضع",
  primary: "اللون الأساسي",
  accent: "اللون الثانوي",
  fontFamily: "عائلة الخط",
  baseSize: "مقاس النص",
  headingWeight: "وزن العناوين",
  roleSizes: "مقاسات الأدوار",
  lineHeight: "ارتفاع السطر",
  radius: "استدارة الحواف",
  radiusRoles: "أدوار الاستدارة",
  spacingUnit: "وحدة المسافات",
  cardPadding: "حشو الكروت",
  tablePadding: "حشو الجداول",
  gap: "الفجوة بين الكروت",
  density: "الكثافة",
  headerHeight: "ارتفاع الرأس",
  rowHeight: "ارتفاع الصف",
  maxWidth: "أقصى عرض",
  iconSize: "حجم الأيقونات",
  printScale: "تكبير الطباعة",
  sidebarCompact: "الشريط المضغوط",
};

export function densityLabel(density: ThemeDensity): string {
  return (
    densityOptions.find((option) => option.value === density)?.label ?? density
  );
}

export function sizeBucket(px: number): "small" | "medium" | "large" {
  if (px <= 14) return "small";
  if (px <= 18) return "medium";
  return "large";
}

export function bucketToSize(fontSize?: string | null): number {
  if (fontSize === "small") return 14;
  if (fontSize === "large") return 18;
  return 16;
}

export function defaultRoleSizes(): RoleSizes {
  return typeRoles.reduce((acc, role) => {
    acc[role.key] = role.base;
    return acc;
  }, {} as RoleSizes);
}

export function readExtras(): Partial<Extras> {
  if (typeof window === "undefined") return {};
  try {
    const raw = window.localStorage.getItem(extrasKey);
    return raw ? (JSON.parse(raw) as Partial<Extras>) : {};
  } catch {
    return {};
  }
}

export function writeExtras(draft: AppearanceDraft): void {
  if (typeof window === "undefined") return;
  const extras: Extras = {
    paletteId: draft.paletteId,
    radius: draft.radius,
    radiusRoles: draft.radiusRoles,
    density: draft.density,
    printScale: draft.printScale,
    lineHeight: draft.lineHeight,
    spacingUnit: draft.spacingUnit,
    cardPadding: draft.cardPadding,
    tablePadding: draft.tablePadding,
    gap: draft.gap,
    headerHeight: draft.headerHeight,
    rowHeight: draft.rowHeight,
    maxWidth: draft.maxWidth,
    iconSize: draft.iconSize,
    headingWeight: draft.headingWeight,
    roleSizes: draft.roleSizes,
  };
  window.localStorage.setItem(extrasKey, JSON.stringify(extras));
}

export function defaultDraft(prefs: AppearancePrefs): AppearanceDraft {
  const extras = readExtras();
  const stored = prefs.primary_color?.trim() || null;
  const matched = stored
    ? themePalettes.find(
        (p) => p.primary.toLowerCase() === stored.toLowerCase(),
      )
    : undefined;
  const extraPalette = extras.paletteId
    ? themePalettes.find((p) => p.id === extras.paletteId)
    : undefined;
  // The stock app colour matches no palette, so a screen nobody has themed yet
  // opens on the default theme rather than a half-applied one.
  const palette: ThemePalette = matched ?? extraPalette ?? themePalettes[0];
  const primary =
    stored && (matched || extraPalette) ? stored : palette.primary;
  return {
    paletteId: palette.id,
    mode: (prefs.theme as AppearanceDraft["mode"]) ?? "system",
    primary,
    accent: prefs.accent_color ?? palette.primary,
    fontFamily: prefs.font_family ?? "Cairo",
    baseSize: bucketToSize(prefs.font_size),
    headingWeight: extras.headingWeight ?? 600,
    roleSizes: extras.roleSizes ?? defaultRoleSizes(),
    lineHeight: extras.lineHeight ?? 1.75,
    radius: extras.radius ?? 12,
    radiusRoles: extras.radiusRoles ?? {
      table: 4,
      button: 6,
      card: 8,
      dialog: 12,
    },
    spacingUnit: extras.spacingUnit ?? 4,
    cardPadding: extras.cardPadding ?? 16,
    tablePadding: extras.tablePadding ?? 12,
    gap: extras.gap ?? 12,
    density: extras.density ?? "comfortable",
    headerHeight: extras.headerHeight ?? 56,
    rowHeight: extras.rowHeight ?? 40,
    maxWidth: extras.maxWidth ?? 1440,
    iconSize: extras.iconSize ?? 18,
    printScale: extras.printScale ?? 100,
    sidebarCompact: prefs.sidebar_compact ?? false,
  };
}
