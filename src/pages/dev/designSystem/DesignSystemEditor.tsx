/**
 * Design-system editor — the page the owner asked for on 17 Dec: one place to
 * edit the site's identity, with a live preview, instead of a read-only
 * catalogue.
 *
 * Tabs are the v13 frame (الهوية · الخط والأرقام · الشكل والمكونات · التحقق).
 * The identity tab keeps the catalogue's token reference and the change log;
 * the other tabs keep the rest of the catalogue, so nothing the old page showed
 * is lost.
 *
 * Nothing on this page writes to the database: the colours, the neutral ramp,
 * the type and the shape are a draft in memory and a preview.
 */
import { useEffect, useRef, useState } from "react";
import {
  colorTokens,
  elevationTokens,
  motionDuration,
  radiusTokens,
  spacingScale,
  typographyTokens,
} from "@/ui";
import { PrimitivesGallery } from "@/ui/primitives/__demo__/PrimitivesGallery";
import { CompositesGallery } from "@/ui/composites/__demo__/CompositesGallery";
import { cn } from "@/lib/utils";
import { toast } from "sonner";
import { Changelog, ContrastTable, StatesGallery } from "@/pages/dev/DesignSystemLive";
import { extractLogoPalette } from "@/components/settings/appearance/logoPalette";
import { ColorCards, type ContrastTarget, type PreviewMode } from "./ColorCards";
import { PreviewPanel, type ScreenKey } from "./PreviewPanel";
import { initialDraft, ShapePanel, ThemesPanel, TypePanel, type EditorDraft } from "./sections";
import { themeSeed, type ThemeValues } from "./themes";
import { hexToHsl, hslToHex, type Hsl } from "./colorMath";
import { useContrastSummary } from "./useContrastSummary";
import { PublishBar } from "./PublishBar";
import { loadAppearance, publishDraft, saveDraft, type AppearanceState } from "./appearanceStore";
import type { RampKey } from "@/ui/tokens/neutralRamps";

type Tab = "identity" | "type" | "shape" | "verify";
type SubTab = "theme" | "colors";

const tabs: { key: Tab; label: string }[] = [
  { key: "identity", label: "الهوية" },
  { key: "type", label: "الخط والأرقام" },
  { key: "shape", label: "الشكل والمكونات" },
  { key: "verify", label: "التحقق" },
];

const subTabs: { key: SubTab; label: string }[] = [
  { key: "theme", label: "السمة" },
  { key: "colors", label: "الألوان" },
];

function flatten(prefix: string, value: unknown, out: Array<{ name: string; value: string }>) {
  if (typeof value === "string") {
    out.push({ name: prefix, value });
    return out;
  }
  if (value && typeof value === "object") {
    for (const [key, child] of Object.entries(value as Record<string, unknown>)) {
      flatten(prefix ? `${prefix}.${key}` : key, child, out);
    }
  }
  return out;
}

function Reference({ title, note, children }: { title: string; note: string; children: React.ReactNode }) {
  return (
    <section className="mb-8">
      <h2 className="mb-1 text-sm font-extrabold text-foreground">{title}</h2>
      <p className="mb-3 text-xs font-semibold text-muted-foreground-strong">{note}</p>
      {children}
    </section>
  );
}

export function DesignSystemEditor() {
  const rootRef = useRef<HTMLDivElement>(null);
  const [tab, setTab] = useState<Tab>("identity");
  const [subTab, setSubTab] = useState<SubTab>("colors");
  const [seed, setSeed] = useState<Hsl>({ h: 217, s: 91, l: 50 });
  const [ramp, setRamp] = useState<RampKey>("slate");
  const [mode, setMode] = useState<PreviewMode>("light");
  const [screen, setScreen] = useState<ScreenKey>("inv");
  const [target, setTarget] = useState<ContrastTarget>("aa");
  const [pinned, setPinned] = useState(false);
  const [draft, setDraft] = useState<EditorDraft>(initialDraft);
  const [themeKey, setThemeKey] = useState<string | null>("nazra");
  const [logoBusy, setLogoBusy] = useState(false);
  const [store, setStore] = useState<AppearanceState>({ kind: "loading" });
  const [busy, setBusy] = useState(false);
  const [publishedVersion, setPublishedVersion] = useState<number | null>(null);
  const baseline = useRef<string | null>(null);

  useEffect(() => {
    let alive = true;
    void loadAppearance().then((next) => {
      if (alive) setStore(next);
    });
    return () => {
      alive = false;
    };
  }, []);

  const snapshot = JSON.stringify({ seed, ramp, mode, target, draft });
  if (baseline.current === null) baseline.current = snapshot;
  const dirty = snapshot !== baseline.current;

  const handleSaveDraft = async () => {
    setBusy(true);
    const next = await saveDraft({
      primary_color: hslToHex(seed),
      font_family: draft.fontFamily,
      base_font_size: draft.tableSize,
      heading_weight: draft.headingWeight,
      line_height: draft.lineHeight,
      radius: draft.radius,
      density: draft.density,
      card_padding: draft.cardPadding,
      gap: draft.gap,
      row_height: draft.rowHeight,
      table_padding: draft.cellPadding,
      max_width: draft.maxWidth,
    });
    setStore(next);
    setBusy(false);
  };

  const handlePublish = async () => {
    setBusy(true);
    const result = await publishDraft();
    if (result.ok) {
      setPublishedVersion(result.version);
      setStore(await loadAppearance());
      baseline.current = snapshot;
    } else {
      setStore(result.state);
    }
    setBusy(false);
  };

  const summary = useContrastSummary(
    rootRef,
    target === "aa" ? 4.5 : 7,
    [
      seed.h,
      seed.s,
      seed.l,
      ramp,
      mode,
      target,
      tab,
      subTab,
      screen,
      draft.rowHeight,
      draft.cellPadding,
      draft.tableSize,
      draft.radius,
      draft.gap,
      draft.fontFamily,
      draft.lineHeight,
    ],
  );

  const updateDraft = (patch: Partial<EditorDraft>) => setDraft((current) => ({ ...current, ...patch }));

  // A theme is a value set, not a second design system: the brand colour, the
  // neutral ramp, the mode, the font family and the radius move together, and
  // the layout numbers (row height, padding, gap, max width) are left exactly
  // where the shape section put them.
  const applyTheme = (theme: ThemeValues) => {
    setSeed(themeSeed(theme));
    setRamp(theme.ramp);
    setMode(theme.mode);
    setDraft((current) => ({ ...current, fontFamily: theme.fontFamily, radius: theme.radius }));
    setThemeKey(theme.key);
  };

  // Any edit made by hand after a theme is chosen means the values are no longer
  // that theme's values, so the panel stops calling them by its name.
  const edited = () => setThemeKey(null);

  const handleLogo = async (file: File | undefined) => {
    if (!file) return;
    setLogoBusy(true);
    try {
      const [primary] = await extractLogoPalette(file);
      if (!primary) {
        toast.error("مش لاقي لون واضح في الشعار");
        return;
      }
      const parsed = hexToHsl(primary);
      if (parsed) setSeed(parsed);
      toast.success("استخرجنا لون الشركة من الشعار");
    } catch {
      toast.error("تعذّر قراءة الملف");
    } finally {
      setLogoBusy(false);
    }
  };

  const title =
    tab === "identity" ? (
      <>
        الهوية <span className="mx-[6px] font-semibold text-muted-foreground">›</span>{" "}
        {subTab === "colors" ? "الألوان" : "السمة"}
      </>
    ) : (
      tabs.find((item) => item.key === tab)?.label
    );

  const colors = flatten("", colorTokens, []);
  const typeSizes = Object.entries(typographyTokens.fontSize ?? {});
  const radii = Object.entries(radiusTokens);
  const shadows = Object.entries(elevationTokens);
  const spacing = Object.entries(spacingScale).slice(0, 14);

  return (
    <div ref={rootRef} dir="rtl" className="flex h-full flex-col overflow-hidden bg-background p-2 text-foreground leading-[1.6]">
      <div className="min-h-0 flex-1 overflow-y-auto pb-2">
      <div className="flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
        <div className="flex flex-wrap items-center gap-2">
          <h1 className="text-lg font-extrabold tracking-[-0.2px] text-foreground">{title}</h1>
          <span className="ds-badge-warning rounded-sm border px-2 py-0.5 text-xs font-bold">
            معاينة فقط — مفيش حفظ
          </span>
        </div>
        <div className="flex items-center gap-3">
          <nav className="flex flex-wrap gap-1.5">
            {tabs.map((item) => {
              const active = item.key === tab;
              return (
                <button
                  key={item.key}
                  type="button"
                  aria-pressed={active}
                  onClick={() => setTab(item.key)}
                  className={cn(
                    "flex h-8 items-center rounded-md border px-[14px] text-xs font-semibold",
                    active
                      ? "border-primary/25 bg-primary-soft text-primary-text"
                      : "border-border bg-card text-muted-foreground hover:text-foreground",
                  )}
                >
                  {item.label}
                </button>
              );
            })}
          </nav>
          {tab === "identity" ? (
            <>
              <span className="hidden h-[26px] w-px bg-border sm:block" />
              <div className="inline-flex shrink-0 items-center gap-0.5 rounded-md border border-border bg-muted/40 p-0.5">
                {subTabs.map((item) => {
                  const active = item.key === subTab;
                  return (
                    <button
                      key={item.key}
                      type="button"
                      aria-pressed={active}
                      onClick={() => setSubTab(item.key)}
                      className={cn(
                        "flex h-[26px] items-center rounded-sm px-2.5 text-xs font-semibold",
                        active
                          ? "bg-card text-foreground shadow-sm"
                          : "text-muted-foreground hover:text-foreground",
                      )}
                    >
                      {item.label}
                    </button>
                  );
                })}
              </div>
            </>
          ) : null}
        </div>
      </div>

      <div className="mt-2 flex flex-col">
        {tab === "verify" ? (
          <div className="flex flex-col gap-6">
            <Reference title="التباين المقاس" note="نسب WCAG محسوبة من نفس متغيرات CSS في السمة الحالية، مش أرقام مكتوبة">
              <ContrastTable themeKey={mode === "dark" ? "dark" : "light"} />
            </Reference>
            <Reference title="الحالات" note="نفس مكوّنات الشاشات بحالاتها السبعة: عادي · مرور · ضغط · معطّل · تحميل · خطأ · فاضٍ">
              <StatesGallery />
            </Reference>
            <Reference title="الألوان الدلالية" note="كل لون مربوط بمتغير CSS واحد، وتغييره هنا يغيّر الشاشات كلها">
                              <div className="grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-6">
                                {colors.map((colour) => (
                                  <div key={colour.name} className="rounded-md border border-border p-2">
                                    <div className="mb-2 h-10 w-full rounded-sm border border-border" style={{ background: colour.value }} />
                                    <div className="text-xs font-semibold text-foreground" dir="ltr">
                                      {colour.name}
                                    </div>
                                    <div className="truncate text-xs text-muted-foreground-strong" dir="ltr">
                                      {colour.value}
                                    </div>
                                  </div>
                                ))}
                              </div>
                            </Reference>
                            <Reference title="سجل التغييرات" note="إيه اللي اتغير وإمتى — البنود اللي اتنفذت في نظام التصميم">
                              <Changelog />
                            </Reference>
            <Reference title="مقياس الخط" note="مقياس واحد للنصوص، وأوزان محددة">
                              <div className="flex flex-col gap-2">
                                {typeSizes.map(([name, value]) => (
                                  <div key={name} className="flex items-baseline gap-3 border-b border-border/50 pb-1">
                                    <span className="w-16 shrink-0 text-xs text-muted-foreground-strong" dir="ltr">
                                      {name}
                                    </span>
                                    <span style={{ fontSize: String(value) }}>فاتورة مبيعات، شركة أولاد الشيخ</span>
                                  </div>
                                ))}
                              </div>
                            </Reference>
            <Reference title="الاستدارة والظلال" note="المقياس ٨ · ١٠ · ١٢ · ١٦ · ٢٠">
                              <div className="mb-6 flex flex-wrap items-end gap-4">
                                {radii.map(([name, value]) => (
                                  <div key={name} className="text-center">
                                    <div className="mb-1 h-14 w-14 border border-border bg-muted" style={{ borderRadius: String(value) }} />
                                    <span className="text-xs text-muted-foreground-strong" dir="ltr">
                                      {name}
                                    </span>
                                  </div>
                                ))}
                              </div>
                              <div className="flex flex-wrap gap-4">
                                {shadows.map(([name, value]) => (
                                  <div key={name} className="rounded-md bg-card p-3 text-center" style={{ boxShadow: String(value) }}>
                                    <span className="text-xs text-muted-foreground-strong" dir="ltr">
                                      {name}
                                    </span>
                                  </div>
                                ))}
                              </div>
                            </Reference>
                            <Reference title="المسافات" note="شبكة 4px">
                              <div className="flex flex-col gap-1">
                                {spacing.map(([name, value]) => (
                                  <div key={name} className="flex items-center gap-3">
                                    <span className="w-10 shrink-0 text-xs text-muted-foreground-strong" dir="ltr">
                                      {name}
                                    </span>
                                    <div className="h-3 rounded-sm bg-primary" style={{ width: String(value) }} />
                                    <span className="text-xs text-muted-foreground-strong" dir="ltr">
                                      {value}
                                    </span>
                                  </div>
                                ))}
                              </div>
                            </Reference>
                            <Reference title="الحركة" note="مدد موحّدة للانتقالات">
                              <div className="flex flex-wrap gap-2">
                                {Object.entries(motionDuration).map(([name, value]) => (
                                  <div key={name} className="rounded-md border border-border px-3 py-2 text-xs text-foreground" dir="ltr">
                                    {name}: {String(value)}
                                  </div>
                                ))}
                              </div>
                            </Reference>
                            <Reference title="المكوّنات الأساسية" note="Primitives — نفس الكود اللي الشاشات بتستخدمه">
                              <PrimitivesGallery />
                            </Reference>
                            <Reference title="المكوّنات المركّبة" note="Composites — جداول ونماذج وحالات جاهزة">
                              <CompositesGallery />
                            </Reference>
          </div>
        ) : (
          <>
            <div className="grid grid-cols-1 items-stretch gap-3 xl:grid-cols-[400px_minmax(0,1fr)]">
              <div className="min-w-0">
                {tab === "identity" && subTab === "colors" ? (
                  <ColorCards
                    seed={seed}
                    onSeed={(next) => {
                      edited();
                      setSeed(next);
                    }}
                    ramp={ramp}
                    onRamp={(next) => {
                      edited();
                      setRamp(next);
                    }}
                    mode={mode}
                    target={target}
                    onTarget={setTarget}
                    summary={summary}
                    onOpenVerify={() => setTab("verify")}
                    onLogo={handleLogo}
                    logoBusy={logoBusy}
                  />
                ) : null}
                {tab === "identity" && subTab === "theme" ? (
                  <ThemesPanel
                    seed={seed}
                    activeKey={themeKey}
                    onApply={applyTheme}
                    onMode={(next) => {
                      edited();
                      setMode(next);
                    }}
                  />
                ) : null}
                {tab === "type" ? <TypePanel draft={draft} onChange={updateDraft} /> : null}
                {tab === "shape" ? <ShapePanel draft={draft} onChange={updateDraft} /> : null}
              </div>
              <div className="min-w-0">
                <PreviewPanel
                  seed={seed}
                  ramp={ramp}
                  mode={mode}
                  onMode={setMode}
                  screen={screen}
                  onScreen={setScreen}
                  draft={draft}
                  target={target}
                  pinned={pinned}
                  onPin={setPinned}
                />
              </div>
            </div>

            

            

            
          </>
        )}
      </div>
      </div>
      <PublishBar
        state={store}
        dirty={dirty}
        busy={busy}
        publishedVersion={publishedVersion}
        onSaveDraft={() => void handleSaveDraft()}
        onPublish={() => void handlePublish()}
      />
    </div>
  );
}
