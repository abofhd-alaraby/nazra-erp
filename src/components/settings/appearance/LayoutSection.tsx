import { Switch } from "@/components/ui/switch";
import type { AppearanceDraft } from "./draft";
import { maxWidthOptions } from "./draft";
import { SectionCard } from "./SectionCard";
import { Segmented, SliderRow, Stepper } from "./controls";

interface LayoutSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

export function LayoutSection({ draft, onChange }: LayoutSectionProps) {
  return (
    <SectionCard
      index={5}
      title="الأبعاد والكثافة"
      summary={`${draft.maxWidth}px`}
      hint={`${draft.iconSize}px أيقونات`}
    >
      <div className="space-y-1.5">
        <div className="grid grid-cols-2 gap-1">
          <Stepper
            label="ارتفاع الرأس"
            value={draft.headerHeight}
            unit="px"
            min={44}
            max={80}
            step={4}
            onChange={(headerHeight) => onChange({ headerHeight })}
          />
          <Stepper
            label="ارتفاع الصف"
            value={draft.rowHeight}
            unit="px"
            min={28}
            max={56}
            step={2}
            onChange={(rowHeight) => onChange({ rowHeight })}
          />
          <Stepper
            label="حجم الأيقونات"
            value={draft.iconSize}
            unit="px"
            min={14}
            max={28}
            step={1}
            onChange={(iconSize) => onChange({ iconSize })}
          />
          <Stepper
            label="تكبير الطباعة"
            value={draft.printScale}
            unit="%"
            min={80}
            max={120}
            step={5}
            onChange={(printScale) => onChange({ printScale })}
          />
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <span className="text-xs text-foreground">أقصى عرض</span>
          <Segmented
            options={maxWidthOptions.map((value) => ({
              value,
              label: String(value),
            }))}
            value={draft.maxWidth}
            onChange={(maxWidth) => onChange({ maxWidth })}
          />
        </div>

        <SliderRow
          label="تكبير الواجهة"
          value={draft.printScale}
          min={80}
          max={120}
          step={5}
          unit="%"
          onChange={(printScale) => onChange({ printScale })}
        />

        <label className="flex items-center justify-between gap-2 rounded-md border border-border px-2 py-1">
          <span className="text-xs text-foreground">شريط جانبي مضغوط</span>
          <Switch
            checked={draft.sidebarCompact}
            onCheckedChange={(checked) => onChange({ sidebarCompact: checked })}
          />
        </label>
      </div>
    </SectionCard>
  );
}
