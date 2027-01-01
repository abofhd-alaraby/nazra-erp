/**
 * The other three tabs of the design-system editor.
 *
 * Each panel edits the editor's draft in memory; the preview on the identity
 * tab reads the same draft. Nothing is written to the database from here.
 */
import { Check } from "@/ui/icons";
import { availableFonts, themePalettes } from "@/lib/themeManager";
import { cn } from "@/lib/utils";
import type { Hsl } from "./colorMath";
import { hexToHsl } from "./colorMath";

export interface EditorDraft {
  fontFamily: string;
  tableSize: number;
  lineHeight: number;
  radius: number;
  rowHeight: number;
  cellPadding: number;
  gap: number;
}

export const initialDraft: EditorDraft = {
  fontFamily: "Cairo",
  tableSize: 12,
  lineHeight: 1.6,
  radius: 12,
  rowHeight: 40,
  cellPadding: 8,
  gap: 9,
};

export const editorFonts = availableFonts.filter((font) =>
  ["Cairo", "Tajawal", "IBM Plex Sans Arabic", "Almarai"].includes(font.value),
);

function Panel({
  title,
  note,
  children,
}: {
  title: string;
  note: string;
  children: React.ReactNode;
}) {
  return (
    <section className="rounded-lg border border-border bg-card p-4 shadow-sm">
      <div className="mb-3 flex items-center justify-between gap-2">
        <h3 className="text-sm font-extrabold text-foreground">{title}</h3>
        <p className="text-xs font-semibold text-muted-foreground-strong">
          {note}
        </p>
      </div>
      {children}
    </section>
  );
}

function OptionGroup<T extends string | number>({
  label,
  options,
  value,
  onChange,
}: {
  label: string;
  options: { value: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return (
    <div className="flex flex-wrap items-center gap-2">
      <span className="text-xs font-bold text-muted-foreground-strong">
        {label}
      </span>
      <div className="flex gap-0.5 rounded-md border border-border bg-surface-sunken/65 p-0.5">
        {options.map((option) => {
          const active = option.value === value;
          return (
            <button
              key={String(option.value)}
              type="button"
              aria-pressed={active}
              onClick={() => onChange(option.value)}
              className={cn(
                "flex h-[26px] items-center rounded-sm px-[9px] text-xs font-bold",
                active
                  ? "bg-primary text-primary-foreground"
                  : "text-muted-foreground-strong hover:text-foreground",
              )}
            >
              {option.label}
            </button>
          );
        })}
      </div>
    </div>
  );
}

function SliderLine({
  label,
  value,
  min,
  max,
  step = 1,
  unit,
  onChange,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  unit: string;
  onChange: (value: number) => void;
}) {
  return (
    <div className="grid grid-cols-[110px_1fr_54px] items-center gap-[9px]">
      <span className="text-xs font-bold text-muted-foreground-strong">
        {label}
      </span>
      <input
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        aria-label={label}
        onChange={(event) => onChange(Number(event.target.value))}
        className="ds-range h-[22px] w-full"
      />
      <span className="flex h-[26px] items-center text-body font-extrabold tabular-nums text-foreground">
        <bdi dir="ltr">
          {value}
          {unit}
        </bdi>
      </span>
    </div>
  );
}

export function ThemesPanel({
  seed,
  onSeed,
  onMode,
}: {
  seed: Hsl;
  onSeed: (next: Hsl) => void;
  onMode: (mode: "light" | "dark") => void;
}) {
  return (
    <Panel title="السمات" note={`${themePalettes.length} سمات جاهزة`}>
      <div className="grid grid-cols-2 gap-2 lg:grid-cols-3 xl:grid-cols-4">
        {themePalettes.map((palette) => {
          const parsed = hexToHsl(palette.primary);
          const active = parsed ? Math.abs(parsed.h - seed.h) < 3 : false;
          return (
            <button
              key={palette.id}
              type="button"
              aria-pressed={active}
              onClick={() => {
                if (parsed) onSeed(parsed);
                onMode(palette.dark ? "dark" : "light");
              }}
              className={cn(
                "flex flex-col gap-1.5 rounded-md border p-2 text-start",
                active
                  ? "border-primary ring-2 ring-primary/25"
                  : "border-border hover:border-primary/50 hover:bg-muted/40",
              )}
            >
              <span
                className="relative block h-14 overflow-hidden rounded-sm border border-border/60"
                style={{ backgroundColor: palette.background }}
              >
                <span
                  className="absolute inset-x-2 top-2 h-2 rounded-full"
                  style={{ backgroundColor: palette.primary }}
                />
                <span
                  className="absolute inset-x-2 top-5 h-2 rounded-full"
                  style={{ backgroundColor: palette.surface }}
                />
                <span
                  className="absolute inset-x-5 top-8 h-2 rounded-full"
                  style={{ backgroundColor: palette.muted }}
                />
              </span>
              <span className="flex items-center justify-between gap-1">
                <span className="text-xs font-extrabold text-foreground">
                  {palette.name}
                </span>
                {active ? (
                  <span className="inline-flex items-center gap-1 rounded-full bg-primary-soft px-1.5 py-0.5 text-xs font-bold text-primary-text">
                    <Check className="h-3 w-3" />
                    الحالي
                  </span>
                ) : null}
              </span>
              <span
                className="text-xs font-semibold text-muted-foreground-strong"
                dir="ltr"
              >
                {palette.primary} · {palette.ratio}:1
              </span>
            </button>
          );
        })}
      </div>
    </Panel>
  );
}

export function TypePanel({
  draft,
  onChange,
}: {
  draft: EditorDraft;
  onChange: (patch: Partial<EditorDraft>) => void;
}) {
  return (
    <div className="flex flex-col gap-2">
      <Panel title="الخطوط" note="٤ عائلات عربية">
        <div className="grid grid-cols-2 gap-2 lg:grid-cols-4">
          {editorFonts.map((font) => {
            const active = font.value === draft.fontFamily;
            return (
              <button
                key={font.value}
                type="button"
                aria-pressed={active}
                onClick={() => onChange({ fontFamily: font.value })}
                className={cn(
                  "rounded-md border px-2 py-1.5 text-center",
                  active
                    ? "border-primary ring-2 ring-primary/25"
                    : "border-border hover:border-primary/50",
                )}
              >
                <span className="block text-sm font-extrabold text-foreground">
                  {font.label}
                </span>
                <span className="block text-xs text-muted-foreground-strong">
                  عربية
                </span>
              </button>
            );
          })}
        </div>
      </Panel>
      <Panel title="الأرقام والقياسات" note="نفس المقياس في كل الشاشات">
        <div className="flex flex-col gap-2">
          <SliderLine
            label="حجم نص الجداول"
            value={draft.tableSize}
            min={12}
            max={18}
            unit="px"
            onChange={(tableSize) => onChange({ tableSize })}
          />
          <SliderLine
            label="ارتفاع السطر"
            value={draft.lineHeight}
            min={1.4}
            max={2}
            step={0.05}
            unit=""
            onChange={(lineHeight) => onChange({ lineHeight })}
          />
        </div>
      </Panel>
    </div>
  );
}

export function ShapePanel({
  draft,
  onChange,
}: {
  draft: EditorDraft;
  onChange: (patch: Partial<EditorDraft>) => void;
}) {
  return (
    <div className="flex flex-col gap-2">
      <Panel title="الاستدارة" note="المقياس ٨ · ١٠ · ١٢ · ١٦ · ٢٠">
        <OptionGroup
          label="نصف القطر"
          options={[
            { value: 8, label: "8" },
            { value: 10, label: "10" },
            { value: 12, label: "12" },
            { value: 16, label: "16" },
            { value: 20, label: "20" },
          ]}
          value={draft.radius}
          onChange={(radius) => onChange({ radius })}
        />
      </Panel>
      <Panel title="المسافات" note="حشو الخلية والصف والفجوة">
        <div className="flex flex-col gap-2">
          <SliderLine
            label="حشو الخلية"
            value={draft.cellPadding}
            min={4}
            max={16}
            step={2}
            unit="px"
            onChange={(cellPadding) => onChange({ cellPadding })}
          />
          <SliderLine
            label="ارتفاع الصف"
            value={draft.rowHeight}
            min={32}
            max={56}
            step={2}
            unit="px"
            onChange={(rowHeight) => onChange({ rowHeight })}
          />
          <SliderLine
            label="الفجوة بين الكروت"
            value={draft.gap}
            min={4}
            max={20}
            step={1}
            unit="px"
            onChange={(gap) => onChange({ gap })}
          />
        </div>
      </Panel>
    </div>
  );
}
