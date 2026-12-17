import { useEffect, useMemo, useRef, useState } from 'react';
import { Button } from '@/components/ui/button';
import { Loader2, RotateCcw, Save } from '@/ui/icons';
import { toast } from 'sonner';
import { useUserPreferences } from '@/hooks/useUserPreferences';
import { applyTheme, themePalettes } from '@/lib/themeManager';
import { ThemesSection } from './ThemesSection';
import { TypeSection } from './TypeSection';
import { ColorsSection } from './ColorsSection';
import { ShapeSection } from './ShapeSection';
import { LayoutSection } from './LayoutSection';
import { AppearancePreview } from './AppearancePreview';
import { defaultDraft, sizeBucket, writeExtras, type AppearanceDraft } from './draft';

interface AppearanceEditorProps {
  onDataChange?: () => void;
}

export function AppearanceEditor({ onDataChange }: AppearanceEditorProps) {
  const { preferences, updatePreferences, isUpdating } = useUserPreferences();
  const [draft, setDraft] = useState<AppearanceDraft>(() => defaultDraft(preferences));
  const [dirty, setDirty] = useState(false);
  const hydrated = useRef(false);

  useEffect(() => {
    if (hydrated.current) return;
    setDraft(defaultDraft(preferences));
    hydrated.current = true;
  }, [preferences]);

  const palette = useMemo(
    () => themePalettes.find((item) => item.id === draft.paletteId) ?? themePalettes[0],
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
    root.style.setProperty('--radius', `${draft.radius / 16}rem`);
    root.style.setProperty('--app-line-height', String(draft.lineHeight));
    root.setAttribute('data-density-level', draft.density);
    if (draft.density === 'compact') root.setAttribute('data-density', 'compact');
    else root.removeAttribute('data-density');
  }, [draft]);

  const update = (patch: Partial<AppearanceDraft>) => {
    setDraft((current) => ({ ...current, ...patch }));
    setDirty(true);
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
      mode: next.dark ? 'dark' : 'light',
    });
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
    setDirty(false);
    toast.success('تم حفظ إعدادات المظهر');
  };

  const handleReset = () => {
    const fresh = defaultDraft({});
    setDraft(fresh);
    setDirty(true);
    onDataChange?.();
    toast.success('تم إرجاع المظهر للافتراضي — لسه محتاج حفظ');
  };

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-2 rounded-xl border border-border bg-card px-3 py-2 shadow-sm">
        <div>
          <h2 className="text-sm font-semibold text-foreground">إعدادات المظهر</h2>
          <p className="text-[11px] text-muted-foreground">
            الإعدادات دي بتحكم كل الشاشات مرة واحدة، مش الشاشة اللي قدامك بس.
          </p>
        </div>
        <div className="ms-auto flex items-center gap-2">
          {dirty ? (
            <span className="rounded-full bg-warning/15 px-2 py-0.5 text-[11px] font-medium text-warning-text">
              تغييرات غير محفوظة
            </span>
          ) : null}
          <Button variant="outline" size="sm" onClick={handleReset} className="gap-1">
            <RotateCcw className="h-3.5 w-3.5" />
            إرجاع
          </Button>
          <Button size="sm" onClick={handleSave} disabled={isUpdating} className="gap-1">
            {isUpdating ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Save className="h-3.5 w-3.5" />}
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
          />
          <TypeSection draft={draft} onChange={update} />
          <ColorsSection draft={draft} palette={palette} onChange={update} />
          <ShapeSection draft={draft} onChange={update} />
          <LayoutSection draft={draft} onChange={update} />
        </div>
        <div className="self-start xl:sticky xl:top-4">
          <AppearancePreview draft={draft} palette={palette} />
        </div>
      </div>
    </div>
  );
}
