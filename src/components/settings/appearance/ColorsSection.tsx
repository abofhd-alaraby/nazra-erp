import { Check } from '@/ui/icons';
import { presetColors, contrastWhite, type ThemePalette } from '@/lib/themeManager';
import { cn } from '@/lib/utils';
import type { AppearanceDraft } from './draft';
import { contrastRatio, grade } from './contrast';
import { SectionCard } from './SectionCard';

interface ColorsSectionProps {
  draft: AppearanceDraft;
  palette: ThemePalette;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

const gradeLabel: Record<'aa' | 'large' | 'fail', string> = {
  aa: 'AA',
  large: 'AA كبير',
  fail: 'مرفوض',
};

export function ColorsSection({ draft, palette, onChange }: ColorsSectionProps) {
  const rows = [
    { label: 'نص الأساسي على الخلفية', ratio: contrastRatio(draft.primary, palette.background) },
    { label: 'نص الصفحة على السطح', ratio: contrastRatio(palette.ink, palette.surface) },
    { label: 'نص ثانوي على السطح', ratio: contrastRatio(palette.muted, palette.surface) },
    { label: 'أبيض على الأساسي', ratio: contrastRatio(contrastWhite, draft.primary) },
  ];

  const roles = [
    { label: 'الأساسي', value: palette.primary },
    { label: 'الخلفية', value: palette.background },
    { label: 'السطح', value: palette.surface },
    { label: 'النص', value: palette.ink },
    { label: 'الثانوي', value: palette.muted },
  ];

  return (
    <SectionCard index={3} title="الألوان" summary={draft.primary} hint="6 أدوار">
      <div className="grid gap-3">
        <div className="space-y-2">
          <span className="text-xs font-medium text-muted-foreground">اللون الأساسي</span>
          <div className="flex flex-wrap gap-1.5">
            {presetColors.map((color) => {
              const active = color.value.toLowerCase() === draft.primary.toLowerCase();
              return (
                <button
                  key={color.value}
                  type="button"
                  title={color.label}
                  aria-label={color.label}
                  aria-pressed={active}
                  onClick={() => onChange({ primary: color.value })}
                  className={cn(
                    'grid h-8 w-8 place-items-center rounded-md border-2 transition',
                    active ? 'border-foreground' : 'border-transparent hover:border-border',
                  )}
                  style={{ backgroundColor: color.value }}
                >
                  {active ? <Check className="h-4 w-4 text-primary-foreground" /> : null}
                </button>
              );
            })}
          </div>

          <span className="block pt-1 text-xs font-medium text-muted-foreground">أدوار الثيم</span>
          <div className="grid grid-cols-5 gap-1">
            {roles.map((role) => (
              <div key={role.label} className="text-center">
                <span
                  className="block h-8 rounded-md border border-border"
                  style={{ backgroundColor: role.value }}
                />
                <span className="mt-1 block text-[10px] text-muted-foreground">{role.label}</span>
              </div>
            ))}
          </div>
        </div>

        <div className="space-y-1.5">
          <span className="text-xs font-medium text-muted-foreground">فحص التباين</span>
          {rows.map((row) => {
            const verdict = grade(row.ratio);
            return (
              <div
                key={row.label}
                className="flex items-center justify-between gap-2 rounded-md border border-border px-2 py-1.5"
              >
                <span className="text-xs text-foreground">{row.label}</span>
                <span className="flex items-center gap-1.5">
                  <span className="text-sm font-semibold tabular-nums text-foreground">{row.ratio}</span>
                  <span
                    className={cn(
                      'rounded-full px-1.5 py-0.5 text-[10px] font-medium',
                      verdict === 'aa' && 'bg-primary/10 text-primary',
                      verdict === 'large' && 'bg-warning/15 text-warning-text',
                      verdict === 'fail' && 'bg-destructive/10 text-destructive-text',
                    )}
                  >
                    {gradeLabel[verdict]}
                  </span>
                </span>
              </div>
            );
          })}
          <p className="pt-1 text-[11px] text-muted-foreground">
            أي لون تحت 4.5 بيتعلّم هنا، والحفظ بيتقفل لحد ما يتغيّر.
          </p>
        </div>
      </div>
    </SectionCard>
  );
}
