import { Check, Plus } from '@/ui/icons';
import { themePalettes } from '@/lib/themeManager';
import { cn } from '@/lib/utils';
import type { AppearanceDraft } from './draft';
import { SectionCard } from './SectionCard';

const modeOptions: { value: AppearanceDraft['mode']; label: string }[] = [
  { value: 'light', label: 'فاتح' },
  { value: 'dark', label: 'داكن' },
  { value: 'system', label: 'حسب النظام' },
];

interface ThemesSectionProps {
  draft: AppearanceDraft;
  activeName: string;
  onPalette: (id: string) => void;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

export function ThemesSection({ draft, activeName, onPalette, onChange }: ThemesSectionProps) {
  return (
    <SectionCard index={1} title="الثيمات" summary={`${themePalettes.length} ثيمات`} hint={activeName}>
      <div className="grid grid-cols-2 gap-2 lg:grid-cols-3">
        {themePalettes.map((palette) => {
          const active = palette.id === draft.paletteId;
          return (
            <button
              key={palette.id}
              type="button"
              aria-pressed={active}
              onClick={() => onPalette(palette.id)}
              className={cn(
                'flex flex-col gap-1.5 rounded-lg border p-2 text-start transition',
                active
                  ? 'border-primary ring-2 ring-primary/25'
                  : 'border-border hover:border-primary/50 hover:bg-muted/40',
              )}
            >
              <span
                className="relative block h-14 overflow-hidden rounded-md border border-border/60"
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
                <span className="text-sm font-semibold text-foreground">{palette.name}</span>
                {active ? (
                  <span className="inline-flex items-center gap-1 rounded-full bg-primary/10 px-1.5 py-0.5 text-[10px] font-medium text-primary">
                    <Check className="h-3 w-3" />
                    الحالي
                  </span>
                ) : null}
              </span>
              <span className="text-[11px] text-muted-foreground">
                {palette.primary} · {palette.radius}px
              </span>
              <span className="text-[11px] text-muted-foreground">AA · {palette.ratio}:1</span>
            </button>
          );
        })}
        <div className="flex flex-col items-center justify-center gap-1 rounded-lg border border-dashed border-border p-2 text-center">
          <Plus className="h-4 w-4 text-muted-foreground" />
          <span className="text-xs font-medium text-foreground">ثيم جديد</span>
          <span className="text-[10px] leading-tight text-muted-foreground">نسخة من الثيم المختار</span>
        </div>
      </div>

      <div className="mt-3 flex flex-wrap items-center gap-2 rounded-lg border border-border bg-muted/40 px-2 py-2">
        <span className="text-sm font-medium text-foreground">الوضع</span>
        <div className="flex overflow-hidden rounded-md border border-border">
          {modeOptions.map((option) => {
            const active = draft.mode === option.value;
            return (
              <button
                key={option.value}
                type="button"
                aria-pressed={active}
                onClick={() => onChange({ mode: option.value })}
                className={cn(
                  'px-3 py-1 text-xs transition',
                  active
                    ? 'bg-primary text-primary-foreground'
                    : 'bg-card text-muted-foreground hover:bg-muted',
                )}
              >
                {option.label}
              </button>
            );
          })}
        </div>
        <span className="ms-auto text-[11px] text-muted-foreground">
          الوضع لكل مستخدم، والثيم لكل شركة.
        </span>
      </div>

      <p className="mt-2 text-[11px] text-muted-foreground">
        الثيم النشط: {activeName}. الثيم بيتحفظ لكل شركة، والموظف بيختار الوضع بس.
      </p>
    </SectionCard>
  );
}
