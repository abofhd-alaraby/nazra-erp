import { Minus, Plus } from '@/ui/icons';
import { availableFonts } from '@/lib/themeManager';
import { cn } from '@/lib/utils';
import type { AppearanceDraft } from './draft';
import { fontScale } from './draft';
import { SectionCard } from './SectionCard';

interface TypeSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

const families = availableFonts.filter((font) =>
  ['Cairo', 'Tajawal', 'IBM Plex Sans Arabic', 'Almarai'].includes(font.value),
);

export function TypeSection({ draft, onChange }: TypeSectionProps) {
  const index = Math.max(0, fontScale.indexOf(draft.baseSize));
  const step = (delta: number) => {
    const next = fontScale[Math.min(fontScale.length - 1, Math.max(0, index + delta))];
    onChange({ baseSize: next });
  };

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
                'rounded-lg border px-2 py-2 text-center transition',
                active ? 'border-primary ring-2 ring-primary/25' : 'border-border hover:border-primary/50',
              )}
            >
              <span className="block text-base font-semibold text-foreground">{font.label}</span>
              <span className="block text-[11px] text-muted-foreground">عربية · 4 أوزان</span>
            </button>
          );
        })}
      </div>

      <div className="mt-3 space-y-2">
        <div className="flex items-center justify-between rounded-lg border border-border px-2 py-1.5">
          <span className="text-sm text-foreground">مقاس النص</span>
          <div className="flex items-center gap-1">
            <button
              type="button"
              aria-label="أصغر"
              onClick={() => step(-1)}
              className="grid h-7 w-7 place-items-center rounded-md border border-border text-muted-foreground hover:bg-muted"
            >
              <Minus className="h-3.5 w-3.5" />
            </button>
            <span className="min-w-14 text-center text-sm font-semibold tabular-nums text-foreground">
              {draft.baseSize}px
            </span>
            <button
              type="button"
              aria-label="أكبر"
              onClick={() => step(1)}
              className="grid h-7 w-7 place-items-center rounded-md border border-border text-muted-foreground hover:bg-muted"
            >
              <Plus className="h-3.5 w-3.5" />
            </button>
          </div>
        </div>

        <label className="flex items-center gap-3 rounded-lg border border-border px-2 py-1.5">
          <span className="text-sm text-foreground">ارتفاع السطر</span>
          <input
            type="range"
            min={1.2}
            max={2}
            step={0.05}
            value={draft.lineHeight}
            onChange={(event) => onChange({ lineHeight: Number(event.target.value) })}
            className="ms-auto w-40 accent-primary"
          />
          <span className="w-10 text-end text-sm tabular-nums text-foreground">
            {draft.lineHeight.toFixed(2)}
          </span>
        </label>

        <p className="text-[11px] text-muted-foreground">
          سلم المقاسات: {fontScale.join(' · ')} — العدّاد بيمشي على السلم، مفيش مقاس حر. أصغر مقاس مسموح 12px.
        </p>
      </div>
    </SectionCard>
  );
}
