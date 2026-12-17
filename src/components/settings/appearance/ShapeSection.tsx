import { cn } from '@/lib/utils';
import type { AppearanceDraft } from './draft';
import { densityOptions, densityLabel, radiusSteps } from './draft';
import { SectionCard } from './SectionCard';

interface ShapeSectionProps {
  draft: AppearanceDraft;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

export function ShapeSection({ draft, onChange }: ShapeSectionProps) {
  return (
    <SectionCard index={4} title="الاستدارة والمسافات" summary={`${draft.radius}px · ${densityLabel(draft.density)}`} hint="الحد الأقصى 20px">
      <div className="space-y-2">
        <div className="flex flex-wrap items-center gap-2">
          <span className="text-sm text-foreground">استدارة الحواف</span>
          <input
            type="range"
            min={0}
            max={20}
            step={2}
            value={draft.radius}
            onChange={(event) => onChange({ radius: Number(event.target.value) })}
            className="ms-auto min-w-32 flex-1 accent-primary"
          />
          <span className="w-12 text-end text-sm font-semibold tabular-nums text-foreground">
            {draft.radius}px
          </span>
        </div>
        <div className="flex justify-between px-1">
          {radiusSteps.map((value) => (
            <button
              key={value}
              type="button"
              onClick={() => onChange({ radius: value })}
              className={cn(
                'rounded px-1 text-[10px] tabular-nums',
                value === draft.radius ? 'font-semibold text-primary' : 'text-muted-foreground',
              )}
            >
              {value}
            </button>
          ))}
        </div>

        <div className="flex flex-wrap items-center gap-2 pt-1">
          <span className="text-sm text-foreground">الكثافة</span>
          <div className="ms-auto flex flex-wrap overflow-hidden rounded-md border border-border">
            {densityOptions.map((option) => {
              const active = option.value === draft.density;
              return (
                <button
                  key={option.value}
                  type="button"
                  aria-pressed={active}
                  onClick={() => onChange({ density: option.value })}
                  className={cn(
                    'px-3 py-1 text-xs transition',
                    active
                      ? 'bg-primary text-primary-foreground'
                      : 'bg-card text-muted-foreground hover:bg-muted',
                  )}
                >
                  {option.label}
                  <span className="ms-1 text-[10px] opacity-70">{option.hint}</span>
                </button>
              );
            })}
          </div>
        </div>
      </div>
    </SectionCard>
  );
}
