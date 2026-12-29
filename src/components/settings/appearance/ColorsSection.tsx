import { useState } from "react";
import { Check, Image } from "@/ui/icons";
import {
  presetColors,
  contrastWhite,
  type ThemePalette,
} from "@/lib/themeManager";
import { cn } from "@/lib/utils";
import { toast } from "sonner";
import type { AppearanceDraft } from "./draft";
import { contrastRatio, grade, ramp } from "./contrast";
import { extractLogoPalette } from "./logoPalette";
import { SectionCard } from "./SectionCard";
import { Hex } from "./controls";

interface ColorsSectionProps {
  draft: AppearanceDraft;
  palette: ThemePalette;
  onChange: (patch: Partial<AppearanceDraft>) => void;
}

const gradeLabel: Record<"aa" | "large" | "fail", string> = {
  aa: "AA",
  large: "AA كبير",
  fail: "مرفوض",
};

const semanticRoles = [
  { label: "أساسي", css: "hsl(var(--primary))" },
  { label: "ثانوي", css: "hsl(var(--secondary))" },
  { label: "نجاح", css: "hsl(var(--success))" },
  { label: "تحذير", css: "hsl(var(--warning))" },
  { label: "خطر", css: "hsl(var(--destructive))" },
  { label: "معلومات", css: "hsl(var(--info))" },
  { label: "محايد", css: "hsl(var(--muted))" },
  { label: "حدود", css: "hsl(var(--border))" },
];

export function ColorsSection({
  draft,
  palette,
  onChange,
}: ColorsSectionProps) {
  const [busy, setBusy] = useState(false);
  const steps = ramp(draft.primary);

  const rows = [
    {
      label: "نص الأساسي على الخلفية",
      ratio: contrastRatio(draft.primary, palette.background),
    },
    {
      label: "نص الصفحة على السطح",
      ratio: contrastRatio(palette.ink, palette.surface),
    },
    {
      label: "نص ثانوي على السطح",
      ratio: contrastRatio(palette.muted, palette.surface),
    },
    {
      label: "أبيض على الأساسي",
      ratio: contrastRatio(contrastWhite, draft.primary),
    },
  ];

  const handleLogo = async (file: File | undefined) => {
    if (!file) return;
    setBusy(true);
    try {
      const [primary, secondary] = await extractLogoPalette(file);
      if (!primary) {
        toast.error("مش لاقي لون واضح في الشعار");
        return;
      }
      onChange({
        primary,
        accent: secondary ?? draft.accent,
        paletteId: "custom",
      });
      toast.success("استخرجت الباليت من الشعار");
    } catch {
      toast.error("تعذّر قراءة الملف");
    } finally {
      setBusy(false);
    }
  };

  return (
    <SectionCard
      index={3}
      title="الألوان"
      summary={<Hex value={draft.primary} />}
      hint="8 أدوار"
    >
      <div className="space-y-2">
        <div className="flex items-center justify-between">
          <span className="text-xs font-medium text-muted-foreground">
            اللون الأساسي
          </span>
          <label className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-border px-2 py-0.5 text-[11px] text-foreground hover:bg-muted">
            <Image className="h-3.5 w-3.5" />
            {busy ? "بيقرأ…" : "استخراج الباليت من الشعار"}
            <input
              type="file"
              accept="image/*"
              className="hidden"
              onChange={(event) => handleLogo(event.target.files?.[0])}
            />
          </label>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {presetColors.map((color) => {
            const active =
              color.value.toLowerCase() === draft.primary.toLowerCase();
            return (
              <button
                key={color.value}
                type="button"
                title={color.label}
                aria-label={color.label}
                aria-pressed={active}
                onClick={() =>
                  onChange({ primary: color.value, paletteId: "custom" })
                }
                className={cn(
                  "grid h-8 w-8 place-items-center rounded-md border-2 transition",
                  active
                    ? "border-foreground"
                    : "border-transparent hover:border-border",
                )}
                style={{ backgroundColor: color.value }}
              >
                {active ? (
                  <Check className="h-4 w-4 text-primary-foreground" />
                ) : null}
              </button>
            );
          })}
        </div>

        <div className="flex items-center justify-between">
          <span className="text-xs font-medium text-muted-foreground">
            اللون الثانوي
          </span>
          <span className="text-[11px] text-muted-foreground">
            <Hex value={draft.accent} />
          </span>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {presetColors.slice(0, 6).map((color) => {
            const active =
              color.value.toLowerCase() === draft.accent.toLowerCase();
            return (
              <button
                key={color.value}
                type="button"
                aria-label={`ثانوي ${color.label}`}
                aria-pressed={active}
                onClick={() => onChange({ accent: color.value })}
                className={cn(
                  "h-6 w-6 rounded-md border-2 transition",
                  active
                    ? "border-foreground"
                    : "border-transparent hover:border-border",
                )}
                style={{ backgroundColor: color.value }}
              />
            );
          })}
        </div>

        <span className="block text-xs font-medium text-muted-foreground">
          سلّم الأساسي
        </span>
        <div className="grid grid-cols-6 gap-1">
          {steps.map((step) => (
            <div key={step} className="text-center">
              <span
                className="block h-7 rounded-md border border-border"
                style={{ backgroundColor: step }}
              />
              <span className="mt-0.5 block text-[9px] text-muted-foreground">
                <Hex value={step} />
              </span>
            </div>
          ))}
        </div>

        <span className="block text-xs font-medium text-muted-foreground">
          الأدوار الدلالية
        </span>
        <div className="grid grid-cols-4 gap-1">
          {semanticRoles.map((role) => (
            <div key={role.label} className="text-center">
              <span
                className="block h-6 rounded-md border border-border"
                style={{ backgroundColor: role.css }}
              />
              <span className="mt-0.5 block text-[10px] text-muted-foreground">
                {role.label}
              </span>
            </div>
          ))}
        </div>

        <span className="block text-xs font-medium text-muted-foreground">
          فحص التباين
        </span>
        {rows.map((row) => {
          const verdict = grade(row.ratio);
          return (
            <div
              key={row.label}
              className="flex items-center justify-between gap-2 rounded-md border border-border px-2 py-1"
            >
              <span className="text-[11px] text-foreground">{row.label}</span>
              <span className="flex items-center gap-1.5">
                <span className="text-xs font-semibold tabular-nums text-foreground">
                  {row.ratio}
                </span>
                <span
                  className={cn(
                    "rounded-full px-1.5 py-0.5 text-[10px] font-medium",
                    verdict === "aa" && "bg-primary/10 text-primary",
                    verdict === "large" && "bg-warning/15 text-warning-text",
                    verdict === "fail" &&
                      "bg-destructive/10 text-destructive-text",
                  )}
                >
                  {gradeLabel[verdict]}
                </span>
              </span>
            </div>
          );
        })}
      </div>
    </SectionCard>
  );
}
