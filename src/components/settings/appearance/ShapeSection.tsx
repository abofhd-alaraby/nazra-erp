import type { AppearanceDraft, RadiusRoles } from "./draft";
import { densityOptions, densityLabel, radiusSteps } from "./draft";
import { SectionCard } from "./SectionCard";
import { Segmented, SliderRow, Stepper } from "./controls";
import { cn } from "@/lib/utils";

interface ShapeSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

const radiusRoleLabels: { key: keyof RadiusRoles; label: string }[] = [
  { key: "table", label: "جدول" },
  { key: "button", label: "زر" },
  { key: "card", label: "كارت" },
  { key: "dialog", label: "نافذة" },
];

export function ShapeSection({ draft, onChange }: ShapeSectionProps) {
  const setRole = (key: keyof RadiusRoles, value: number) =>
    onChange({ radiusRoles: { ...draft.radiusRoles, [key]: value } });

  return (
    <SectionCard
      index={4}
      title="الاستدارة والمسافات"
      summary={`${draft.radius}px · ${densityLabel(draft.density)}`}
      hint="الحد الأقصى 20px"
    >
      <div className="space-y-1.5">
        <SliderRow
          label="استدارة الحواف"
          value={draft.radius}
          min={0}
          max={20}
          step={2}
          unit="px"
          onChange={(radius) => onChange({ radius })}
        />
        <div className="flex justify-between px-1">
          {radiusSteps.map((value) => (
            <button
              key={value}
              type="button"
              onClick={() => onChange({ radius: value })}
              className={cn(
                "rounded px-1 text-[10px] tabular-nums",
                value === draft.radius
                  ? "font-semibold text-primary"
                  : "text-muted-foreground",
              )}
            >
              {value}
            </button>
          ))}
        </div>

        <span className="block pt-1 text-xs font-medium text-muted-foreground">
          أدوار الاستدارة
        </span>
        <div className="grid grid-cols-2 gap-1">
          {radiusRoleLabels.map((role) => (
            <Stepper
              key={role.key}
              label={role.label}
              value={draft.radiusRoles[role.key]}
              unit="px"
              min={0}
              max={24}
              onChange={(value) => setRole(role.key, value)}
            />
          ))}
        </div>

        <SliderRow
          label="وحدة المسافات"
          value={draft.spacingUnit}
          min={2}
          max={8}
          unit="px"
          onChange={(spacingUnit) => onChange({ spacingUnit })}
        />
        <div className="grid grid-cols-2 gap-1">
          <Stepper
            label="حشو الكروت"
            value={draft.cardPadding}
            unit="px"
            min={8}
            max={32}
            step={2}
            onChange={(cardPadding) => onChange({ cardPadding })}
          />
          <Stepper
            label="حشو الجداول"
            value={draft.tablePadding}
            unit="px"
            min={4}
            max={24}
            step={2}
            onChange={(tablePadding) => onChange({ tablePadding })}
          />
          <Stepper
            label="الفجوة بين الكروت"
            value={draft.gap}
            unit="px"
            min={4}
            max={32}
            step={2}
            onChange={(gap) => onChange({ gap })}
          />
        </div>

        <div className="flex flex-wrap items-center gap-2 pt-1">
          <span className="text-xs text-foreground">الكثافة</span>
          <Segmented
            options={densityOptions.map((option) => ({
              value: option.value,
              label: `${option.label} ${option.hint.replace("صف ", "")}`,
            }))}
            value={draft.density}
            onChange={(density) => onChange({ density })}
          />
        </div>
      </div>
    </SectionCard>
  );
}
