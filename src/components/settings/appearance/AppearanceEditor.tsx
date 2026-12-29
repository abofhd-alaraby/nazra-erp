import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Loader2, RotateCcw, Save, Undo2 } from "@/ui/icons";
import { toast } from "sonner";
import { useUserPreferences } from "@/hooks/useUserPreferences";
import { applyTheme, themePalettes } from "@/lib/themeManager";
import { ThemesSection } from "./ThemesSection";
import { TypeSection } from "./TypeSection";
import { ColorsSection } from "./ColorsSection";
import { ShapeSection } from "./ShapeSection";
import { LayoutSection } from "./LayoutSection";
import { AppearancePreview } from "./AppearancePreview";
import { contrastRatio, grade } from "./contrast";
import {
  defaultDraft,
  sizeBucket,
  writeExtras,
  type AppearanceDraft,
} from "./draft";

interface AppearanceEditorProps {
  onDataChange?: () => void;
}

function changedKeys(a: AppearanceDraft, b: AppearanceDraft): string[] {
  return (Object.keys(a) as (keyof AppearanceDraft)[]).filter(
    (key) => JSON.stringify(a[key]) !== JSON.stringify(b[key]),
  );
}

export function AppearanceEditor({ onDataChange }: AppearanceEditorProps) {
  const { preferences, updatePreferences, isUpdating } = useUserPreferences();
  const [draft, setDraft] = useState<AppearanceDraft>(() =>
    defaultDraft(preferences),
  );
  const [saved, setSaved] = useState<AppearanceDraft>(() =>
    defaultDraft(preferences),
  );
  const [lastSavedAt, setLastSavedAt] = useState("—");
  const hydrated = useRef(false);

  useEffect(() => {
    if (hydrated.current) return;
    const initial = defaultDraft(preferences);
    setDraft(initial);
    setSaved(initial);
    hydrated.current = true;
  }, [preferences]);

  const palette = useMemo(
    () =>
      themePalettes.find((item) => item.id === draft.paletteId) ??
      themePalettes[0],
    [draft.paletteId],
  );

  // Everything on this screen is applied live, before saving.
  useEffect(() => {
    applyTheme({
      theme: draft.mode,
      primaryColor: draft.primary,
      accentColor: draft.accent,
      fontFamily: draft.fontFamily,
      fontSize: sizeBucket(draft.baseSize),
      sidebarCompact: draft.sidebarCompact,
    });
    const root = document.documentElement;
    root.style.setProperty("--radius", `${draft.radius / 16}rem`);
    root.style.setProperty("--radius-sm", `${draft.radiusRoles.table}px`);
    root.style.setProperty("--radius-md", `${draft.radiusRoles.button}px`);
    root.style.setProperty("--radius-lg", `${draft.radiusRoles.card}px`);
    root.style.setProperty("--radius-xl", `${draft.radiusRoles.dialog}px`);
    root.style.setProperty("--app-line-height", String(draft.lineHeight));
    root.style.setProperty("--app-gap", `${draft.gap}px`);
    root.style.setProperty("--app-card-pad", `${draft.cardPadding}px`);
    root.style.setProperty("--app-cell-px", `${draft.tablePadding}px`);
    root.style.setProperty("--app-header-h", `${draft.headerHeight}px`);
    root.style.setProperty("--app-row-h", `${draft.rowHeight}px`);
    root.style.setProperty("--app-max-width", `${draft.maxWidth}px`);
    root.style.setProperty("--app-icon", `${draft.iconSize}px`);
    root.setAttribute("data-density-level", draft.density);
    if (draft.density === "compact")
      root.setAttribute("data-density", "compact");
    else root.removeAttribute("data-density");
  }, [draft]);

  const update = (patch: Partial<AppearanceDraft>) => {
    setDraft((current) => ({ ...current, ...patch }));
    onDataChange?.();
  };

  const handlePalette = (id: string) => {
    const next = themePalettes.find((item) => item.id === id);
    if (!next) return;
    update({
      paletteId: next.id,
      primary: next.primary,
      fontFamily: next.fontFamily,
      baseSize: next.fontSize,
      radius: next.radius,
      density: next.density,
      mode: next.dark ? "dark" : "light",
    });
  };

  const handleCopyTheme = () => {
    update({ paletteId: "custom" });
    toast.success("اتعملت نسخة من الثيم — عدّل فيها براحتك");
  };

  const handleResetTheme = () => {
    handlePalette(palette.id);
    toast.success(`رجعنا لثيم ${palette.name}`);
  };

  const handleSave = () => {
    writeExtras(draft);
    updatePreferences({
      theme: draft.mode,
      primary_color: draft.primary,
      accent_color: draft.accent,
      font_family: draft.fontFamily,
      font_size: sizeBucket(draft.baseSize),
      sidebar_compact: draft.sidebarCompact,
    });
    setSaved(draft);
    setLastSavedAt(
      new Date().toLocaleTimeString("ar-EG", {
        hour: "2-digit",
        minute: "2-digit",
      }),
    );
    toast.success("تم حفظ إعدادات المظهر");
  };

  const handleRevert = () => {
    setDraft(saved);
    toast.success("رجعنا لآخر نسخة محفوظة");
  };

  const handleFactory = () => {
    const fresh = defaultDraft({});
    setDraft(fresh);
    onDataChange?.();
    toast.success("إعدادات المصنع — لسه محتاجة حفظ");
  };

  const dirty = changedKeys(draft, saved);
  const ratio = contrastRatio(draft.primary, palette.background);
  const verdict = grade(ratio);

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-2 rounded-xl border border-border bg-card px-3 py-2 shadow-sm">
        <div className="text-start">
          <h2 className="text-sm font-semibold text-foreground">
            إعدادات المظهر
          </h2>
          <p className="text-[11px] text-muted-foreground">
            الإعدادات دي بتحكم كل الشاشات مرة واحدة، مش الشاشة اللي قدامك بس.
          </p>
        </div>
        <div className="ms-auto flex flex-wrap items-center gap-1.5">
          <span className="rounded-full bg-warning/15 px-2 py-0.5 text-[11px] font-medium text-warning-text">
            {dirty.length} تغيير غير محفوظ
          </span>
          <span className="rounded-full border border-border px-2 py-0.5 text-[11px] text-muted-foreground">
            آخر حفظ: {lastSavedAt}
          </span>
          <span
            className={
              verdict === "aa"
                ? "rounded-full bg-primary/10 px-2 py-0.5 text-[11px] font-medium text-primary"
                : "rounded-full bg-destructive/10 px-2 py-0.5 text-[11px] font-medium text-destructive-text"
            }
          >
            فحص التباين: {ratio}
          </span>
          <Button
            variant="outline"
            size="sm"
            onClick={handleRevert}
            className="gap-1"
          >
            <Undo2 className="h-3.5 w-3.5" />
            رجوع لآخر نسخة
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={handleFactory}
            className="gap-1"
          >
            <RotateCcw className="h-3.5 w-3.5" />
            إعدادات المصنع
          </Button>
          <Button
            size="sm"
            onClick={handleSave}
            disabled={isUpdating}
            className="gap-1"
          >
            {isUpdating ? (
              <Loader2 className="h-3.5 w-3.5 animate-spin" />
            ) : (
              <Save className="h-3.5 w-3.5" />
            )}
            حفظ
          </Button>
        </div>
      </div>

      <div className="grid gap-3 xl:grid-cols-[minmax(0,1fr)_minmax(0,400px)] 2xl:grid-cols-[minmax(0,1fr)_minmax(0,520px)]">
        <div className="flex flex-col gap-3">
          <ThemesSection
            draft={draft}
            activeName={palette.name}
            onPalette={handlePalette}
            onChange={update}
            onCopy={handleCopyTheme}
            onResetTheme={handleResetTheme}
          />
          <TypeSection draft={draft} onChange={update} />
          <ColorsSection draft={draft} palette={palette} onChange={update} />
          <ShapeSection draft={draft} onChange={update} />
          <LayoutSection draft={draft} onChange={update} />
        </div>
        <div className="flex flex-col">
          <AppearancePreview
            draft={draft}
            palette={palette}
            dirty={dirty}
            lastSavedAt={lastSavedAt}
            onApplySuggestion={(hex) =>
              update({ primary: hex, paletteId: "custom" })
            }
          />
        </div>
      </div>
    </div>
  );
}
