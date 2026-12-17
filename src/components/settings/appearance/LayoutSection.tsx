import { Switch } from '@/components/ui/switch';
import type { AppearanceDraft } from './draft';
import { SectionCard } from './SectionCard';

interface LayoutSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

export function LayoutSection({ draft, onChange }: LayoutSectionProps) {
  return (
    <SectionCard index={5} title="الأبعاد والكثافة" summary={`${draft.printScale}%`} hint="الطباعة والشريط">
      <div className="space-y-2">
        <div className="flex flex-wrap items-center gap-2">
          <span className="text-sm text-foreground">تكبير الطباعة</span>
          <input
            type="range"
            min={80}
            max={120}
            step={5}
            value={draft.printScale}
            onChange={(event) => onChange({ printScale: Number(event.target.value) })}
            className="ms-auto min-w-32 flex-1 accent-primary"
          />
          <span className="w-12 text-end text-sm font-semibold tabular-nums text-foreground">
            {draft.printScale}%
          </span>
        </div>

        <label className="flex items-center justify-between gap-2 rounded-lg border border-border px-2 py-1.5">
          <span className="text-sm text-foreground">شريط جانبي مضغوط</span>
          <Switch
            checked={draft.sidebarCompact}
            onCheckedChange={(checked) => onChange({ sidebarCompact: checked })}
          />
        </label>

        <p className="text-[11px] text-muted-foreground">
          التكبير بيسري على الطباعة بس. عرض الجداول والمسافات بيتحكم فيه من الكثافة فوق.
        </p>
      </div>
    </SectionCard>
  );
}
