import { Check, Copy, Plus, RotateCcw } from "@/ui/icons";
import { themePalettes } from "@/lib/themeManager";
import { cn } from "@/lib/utils";
import type { AppearanceDraft } from "./draft";
import { densityLabel } from "./draft";
import { SectionCard } from "./SectionCard";
import { Hex, Segmented } from "./controls";

const modeOptions: { value: AppearanceDraft["mode"]; label: string }[] = [
  { value: "light", label: "فاتح" },
  { value: "dark", label: "داكن" },
  { value: "system", label: "حسب النظام" },
];

interface ThemesSectionProps {
  draft: AppearanceDraft;
  activeName: string;
  onPalette: (id: string) => void;
  onChange: (patch: Partial<AppearanceDraft>) => void;
  onCopy: () => void;
  onResetTheme: () => void;
}

export function ThemesSection({
  draft,
  activeName,
  onPalette,
  onChange,
  onCopy,
  onResetTheme,
}: ThemesSectionProps) {
  const active =
    themePalettes.find((p) => p.id === draft.paletteId) ?? themePalettes[0];
  return (
    <SectionCard
      index={1}
      title="الثيمات"
      summary={`${themePalettes.length} ثيمات`}
      hint={activeName}
    >
      <div className="grid grid-cols-2 gap-2 lg:grid-cols-3">
        {themePalettes.map((palette) => {
          const isActive = palette.id === draft.paletteId;
          return (
            <button
              key={palette.id}
              type="button"
              aria-pressed={isActive}
              onClick={() => onPalette(palette.id)}
              className={cn(
                "flex flex-col gap-1.5 rounded-lg border p-2 text-start transition",
                isActive
                  ? "border-primary ring-2 ring-primary/25"
                  : "border-border hover:border-primary/50 hover:bg-muted/40",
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
                <span className="text-sm font-semibold text-foreground">
                  {palette.name}
                </span>
                {isActive ? (
                  <span className="inline-flex items-center gap-1 rounded-full bg-primary/10 px-1.5 py-0.5 text-[10px] font-medium text-primary">
                    <Check className="h-3 w-3" />
                    الحالي
                  </span>
                ) : null}
              </span>
              <span className="text-[11px] text-muted-foreground">
                <Hex value={palette.primary} /> · {palette.radius}px
              </span>
              <span className="text-[11px] text-muted-foreground">
                AA · {palette.ratio}:1
              </span>
            </button>
          );
        })}
        <div className="flex flex-col items-center justify-center gap-1 rounded-lg border border-dashed border-border p-2 text-center">
          <Plus className="h-4 w-4 text-muted-foreground" />
          <span className="text-xs font-medium text-foreground">ثيم جديد</span>
          <span className="text-[10px] leading-tight text-muted-foreground">
            نسخة من الثيم المختار
          </span>
        </div>
      </div>

      <div className="mt-2 grid grid-cols-2 gap-1 rounded-lg border border-border px-2 py-1.5 text-[11px] sm:grid-cols-3">
        <span className="text-muted-foreground">
          الأساسي{" "}
          <b className="ms-1 font-semibold text-foreground">
            <Hex value={draft.primary} />
          </b>
        </span>
        <span className="text-muted-foreground">
          الانحناء{" "}
          <b className="ms-1 font-semibold text-foreground">{draft.radius}px</b>
        </span>
        <span className="text-muted-foreground">
          الكثافة{" "}
          <b className="ms-1 font-semibold text-foreground">
            {densityLabel(draft.density)}
          </b>
        </span>
        <span className="text-muted-foreground">
          الخط{" "}
          <b className="ms-1 font-semibold text-foreground">
            {draft.fontFamily} {draft.baseSize}
          </b>
        </span>
        <span className="text-muted-foreground">
          التكبير{" "}
          <b className="ms-1 font-semibold text-foreground">
            {draft.printScale}%
          </b>
        </span>
        <span className="text-muted-foreground">
          التباين{" "}
          <b className="ms-1 font-semibold text-foreground">{active.ratio}:1</b>
        </span>
      </div>

      <div className="mt-2 flex flex-wrap items-center gap-2 rounded-lg border border-border bg-muted/40 px-2 py-2">
        <span className="text-xs font-medium text-foreground">الوضع</span>
        <Segmented
          options={modeOptions}
          value={draft.mode}
          onChange={(mode) => onChange({ mode })}
        />
        <span className="ms-auto text-[11px] text-muted-foreground">
          الوضع لكل مستخدم، والثيم لكل شركة.
        </span>
      </div>

      <div className="mt-2 flex flex-wrap gap-2">
        <button
          type="button"
          onClick={onCopy}
          className="inline-flex items-center gap-1 rounded-md border border-border px-2 py-1 text-[11px] text-foreground hover:bg-muted"
        >
          <Copy className="h-3.5 w-3.5" />
          نسخ الثيم
        </button>
        <button
          type="button"
          onClick={onResetTheme}
          className="inline-flex items-center gap-1 rounded-md border border-border px-2 py-1 text-[11px] text-foreground hover:bg-muted"
        >
          <RotateCcw className="h-3.5 w-3.5" />
          إعادة ضبط الثيم
        </button>
      </div>

      <p className="mt-2 text-[11px] text-muted-foreground">
        الثيم النشط: {activeName}. الثيم بيتحفظ لكل شركة، والموظف بيختار الوضع
        بس.
      </p>
    </SectionCard>
  );
}
