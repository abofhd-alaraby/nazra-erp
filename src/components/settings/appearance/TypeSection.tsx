import { Upload } from "@/ui/icons";
import { availableFonts } from "@/lib/themeManager";
import { cn } from "@/lib/utils";
import type { AppearanceDraft, TypeRoleKey } from "./draft";
import { typeRoles, weightOptions } from "./draft";
import { SectionCard } from "./SectionCard";
import { Segmented, SliderRow, Stepper } from "./controls";

interface TypeSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

const families = availableFonts.filter((font) =>
  ["Cairo", "Tajawal", "IBM Plex Sans Arabic", "Almarai"].includes(font.value),
);

export function TypeSection({ draft, onChange }: TypeSectionProps) {
  const setRole = (key: TypeRoleKey, value: number) =>
    onChange({ roleSizes: { ...draft.roleSizes, [key]: value } });

  return (
    <SectionCard
      index={2}
      title="الخطوط"
      summary={`${draft.fontFamily} · ${draft.baseSize}px`}
      hint={`${families.length} عائلات`}
    >
      <div className="grid grid-cols-2 gap-2">
        {families.map((font) => {
          const active = font.value === draft.fontFamily;
          return (
            <button
              key={font.value}
              type="button"
              aria-pressed={active}
              onClick={() => onChange({ fontFamily: font.value })}
              className={cn(
                "rounded-lg border px-2 py-1.5 text-center transition",
                active
                  ? "border-primary ring-2 ring-primary/25"
                  : "border-border hover:border-primary/50",
              )}
            >
              <span className="block text-sm font-semibold text-foreground">
                {font.label}
              </span>
              <span className="block text-[10px] text-muted-foreground">
                عربية · 4 أوزان
              </span>
            </button>
          );
        })}
      </div>

      <label className="mt-2 flex cursor-pointer items-center justify-center gap-1 rounded-lg border border-dashed border-border px-2 py-1.5 text-[11px] text-muted-foreground hover:bg-muted/40">
        <Upload className="h-3.5 w-3.5" />
        إضافة خط (WOFF2 / TTF / OTF — حتى 2MB)
        <input type="file" accept=".woff2,.ttf,.otf" className="hidden" />
      </label>

      <div className="mt-2 flex flex-wrap items-center gap-2">
        <span className="text-xs text-foreground">وزن العناوين</span>
        <Segmented
          options={weightOptions.map((w) => ({
            value: w.value,
            label: w.label,
          }))}
          value={draft.headingWeight}
          onChange={(headingWeight) => onChange({ headingWeight })}
        />
      </div>

      <div className="mt-2 grid grid-cols-2 gap-1">
        {typeRoles.map((role) => (
          <Stepper
            key={role.key}
            label={role.label}
            value={draft.roleSizes[role.key]}
            unit="px"
            min={10}
            max={32}
            onChange={(value) => setRole(role.key, value)}
          />
        ))}
      </div>

      <div className="mt-2">
        <SliderRow
          label="ارتفاع السطر"
          value={draft.lineHeight}
          min={1.4}
          max={2}
          step={0.05}
          onChange={(lineHeight) => onChange({ lineHeight })}
        />
      </div>
      <p className="mt-1 text-[11px] text-muted-foreground">
        الافتراضي 1.75 مقفول للعربية — أقل من كده الحروف بتتقارب. أصغر مقاس
        مسموح 12px.
      </p>
    </SectionCard>
  );
}
