/**
 * The other three tabs of the design-system editor.
 *
 * Each panel edits the editor's draft in memory; the preview on the identity
 * tab reads the same draft. Nothing is written to the database from here.
 */
import { useState } from "react";
import { Check } from "@/ui/icons";
import { availableFonts, themePalettes } from "@/lib/themeManager";
import { cn } from "@/lib/utils";
import type { Hsl } from "./colorMath";
import { hexToHsl, hslToHex } from "./colorMath";
import { COMPANY_THEMES, themeContrast, type ThemeValues } from "./themes";

export interface EditorDraft {
  fontFamily: string;
  headingWeight: number;
  tableSize: number;
  lineHeight: number;
  radius: number;
  density: "compact" | "comfortable" | "wide";
  cardPadding: number;
  borderWidth: number;
  shadow: "none" | "soft" | "medium";
  maxWidth: 1280 | 1440 | 1600;
  rowHeight: number;
  cellPadding: number;
  gap: number;
}

export const initialDraft: EditorDraft = {
  fontFamily: "Cairo",
  headingWeight: 600,
  tableSize: 12,
  lineHeight: 1.6,
  radius: 12,
  density: "comfortable",
  cardPadding: 16,
  borderWidth: 1,
  shadow: "soft",
  maxWidth: 1440,
  rowHeight: 40,
  cellPadding: 8,
  gap: 9,
};

/** The four approved families, in the order the approved design lists them. */
const FONT_ORDER = ["Cairo", "Tajawal", "IBM Plex Sans Arabic", "Almarai"];

export const editorFonts = FONT_ORDER.map((name) =>
  availableFonts.find((font) => font.value === name),
).filter((font): font is (typeof availableFonts)[number] => Boolean(font));

function Panel({ title, note, children }: { title: string; note: string; children: React.ReactNode }) {
  return (
    <section className="rounded-lg border border-border bg-card p-4 shadow-sm">
      <div className="mb-3 flex items-center justify-between gap-2">
        <h3 className="text-sm font-extrabold text-foreground">{title}</h3>
        <p className="text-xs font-semibold text-muted-foreground-strong">{note}</p>
      </div>
      {children}
    </section>
  );
}

function OptionGroup<T extends string | number>({
  label,
  options,
  value,
  onChange,
}: {
  label: string;
  options: { value: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return (
    <div className="flex flex-wrap items-center gap-2">
      <span className="text-xs font-bold text-muted-foreground-strong">{label}</span>
      <div className="flex gap-0.5 rounded-md border border-border bg-surface-sunken/65 p-0.5">
        {options.map((option) => {
          const active = option.value === value;
          return (
            <button
              key={String(option.value)}
              type="button"
              aria-pressed={active}
              onClick={() => onChange(option.value)}
              className={cn(
                "flex h-[26px] items-center rounded-sm px-[9px] text-xs font-bold",
                active ? "bg-primary text-primary-foreground" : "text-muted-foreground-strong hover:text-foreground",
              )}
            >
              {option.label}
            </button>
          );
        })}
      </div>
    </div>
  );
}

function SliderLine({
  label,
  value,
  min,
  max,
  step = 1,
  unit,
  onChange,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  unit: string;
  onChange: (value: number) => void;
}) {
  return (
    <div className="grid grid-cols-[110px_1fr_54px] items-center gap-[9px]">
      <span className="text-xs font-bold text-muted-foreground-strong">{label}</span>
      <input
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        aria-label={label}
        onChange={(event) => onChange(Number(event.target.value))}
        className="ds-range h-[22px] w-full"
      />
      <span className="flex h-[26px] items-center text-body font-extrabold tabular-nums text-foreground">
        <bdi dir="ltr">
          {value}
          {unit}
        </bdi>
      </span>
    </div>
  );
}

/** The four themes the company ships with. Nothing else is offered. */

const MODES = [
  { value: "light", label: "فاتح" },
  { value: "dark", label: "داكن" },
  { value: "hc", label: "تباين عالي" },
] as const;

export function ThemesPanel({
  seed,
  activeKey,
  onApply,
  onMode,
}: {
  seed: Hsl;
  activeKey: string | null;
  onApply: (theme: ThemeValues) => void;
  onMode: (next: "light" | "dark" | "hc") => void;
}) {
  const [defaultMode, setDefaultMode] = useState<"light" | "dark" | "hc">("light");
  const [newName, setNewName] = useState("");
  const [newThemeError, setNewThemeError] = useState<string | null>(null);
  const active = COMPANY_THEMES.find((theme) => theme.key === activeKey) ?? null;

  const addTheme = () => {
    const name = newName.trim();
    if (name.length < 2) {
      setNewThemeError("اكتب اسم للسمة الأول");
      return;
    }
    // A new theme is the brand colour and a name. Nothing else is offered, so
    // the contrast the company ships is the contrast that was measured.
    setNewThemeError("السمة الجديدة لازم تعدّي قياس التباين قبل ما تبقى متاحة — القياس لسه ما اتعملش.");
  };

  return (
    <div className="flex flex-col gap-2">
      <Panel title="ثيمات الشركة" note={`${COMPANY_THEMES.length} ثيمات جاهزة`}>
        <div className="flex flex-col gap-1.5">
          {COMPANY_THEMES.map((theme) => {
            const isActive = activeKey === theme.key;
            const check = themeContrast(theme);
            return (
              <button
                key={theme.key}
                type="button"
                aria-pressed={isActive}
                disabled={!check.passes}
                onClick={() => onApply(theme)}
                className={cn(
                  "flex flex-col gap-1 rounded-md border px-2 py-1.5 text-start",
                  isActive ? "border-primary ring-2 ring-primary/25" : "border-border hover:border-primary/50",
                  !check.passes && "cursor-not-allowed opacity-60",
                )}
              >
                <span className="flex items-center justify-between gap-2">
                  <span className="text-xs font-extrabold text-foreground">{theme.name}</span>
                  <span className="flex items-center gap-1">
                    {isActive ? (
                      <em className="rounded-sm bg-primary-soft px-1.5 py-px text-2xs font-extrabold not-italic text-primary-text">
                        نشط
                      </em>
                    ) : null}
                    {theme.key === "nazra" ? (
                      <em className="rounded-sm bg-muted px-1.5 py-px text-2xs font-extrabold not-italic text-muted-foreground">
                        افتراضي
                      </em>
                    ) : null}
                    {check.passes ? (
                      <em className="rounded-sm bg-success/10 px-1.5 py-px text-2xs font-extrabold not-italic text-success-text">
                        بيعدّي التباين
                      </em>
                    ) : (
                      <em className="rounded-sm bg-destructive/10 px-1.5 py-px text-2xs font-extrabold not-italic text-destructive-text">
                        مش بيعدّي — مش متاح
                      </em>
                    )}
                  </span>
                </span>
                <span className="text-2xs leading-relaxed text-muted-foreground">{theme.note}</span>
                <span className="flex flex-wrap items-center gap-x-2 gap-y-1 text-2xs font-semibold text-muted-foreground-strong">
                  {check.pairs.map((pair) => (
                    <span key={pair.label} className="flex items-center gap-1">
                      <span>{pair.label}</span>
                      <bdi dir="ltr" className="tabular-nums text-foreground">
                        {pair.ratio.toFixed(2)}
                      </bdi>
                    </span>
                  ))}
                </span>
                <span className="flex flex-wrap items-center gap-x-2 gap-y-1 text-2xs font-semibold text-muted-foreground-strong">
                  <span>{theme.fontFamily}</span>
                  <span>·</span>
                  <span>
                    انحناء <bdi dir="ltr" className="tabular-nums">{theme.radius}px</bdi>
                  </span>
                  <span>·</span>
                  <span>{theme.mode === "dark" ? "داكن" : theme.mode === "hc" ? "تباين عالي" : "فاتح"}</span>
                </span>
              </button>
            );
          })}
        </div>
        <p className="mt-2 text-2xs font-semibold leading-relaxed text-muted-foreground-strong">
          الثيم بيغيّر لون الشركة والمحايد والوضع والخط والانحناء مع بعض. الأرقام فوق مقاسة من قيم الثيم نفسه: النص
          والثانوي 4.5، الأبيض على لون الشركة 4.5، حدود الحقول 3.
        </p>
      </Panel>

      <Panel title="سمة جديدة" note="لون العلامة واسم — وبس">
        <div className="flex items-center gap-2">
          <span
            className="h-7 w-7 shrink-0 rounded-md border border-border"
            style={{ background: hslToHex(seed) }}
            aria-hidden="true"
          />
          <input
            type="text"
            value={newName}
            onChange={(event) => {
              setNewName(event.target.value);
              setNewThemeError(null);
            }}
            placeholder="اسم السمة"
            className="h-8 min-w-0 flex-1 rounded-md border border-border bg-card px-2 text-xs font-semibold text-foreground"
          />
          <button
            type="button"
            onClick={addTheme}
            className="h-8 shrink-0 rounded-md bg-primary px-3 text-xs font-bold text-primary-foreground"
          >
            إضافة
          </button>
        </div>
        {newThemeError ? (
          <p className="mt-2 text-xs font-bold text-destructive-text">{newThemeError}</p>
        ) : (
          <p className="mt-2 text-xs font-semibold text-muted-foreground-strong">
            السمة الجديدة بتاخد لون الشركة الحالي، ولازم تعدّي قياس التباين قبل ما تبقى متاحة.
          </p>
        )}
      </Panel>

      <Panel title="الوضع" note="الموظف بيختار لنفسه">
        <OptionGroup
          label=""
          options={MODES.map((mode) => ({ value: mode.value, label: mode.label }))}
          value={defaultMode}
          onChange={(next) => {
            setDefaultMode(next);
            onMode(next);
          }}
        />
        <div className="mt-2 flex items-center justify-between text-xs font-semibold text-muted-foreground-strong">
          <span>
            الافتراضي للمستخدمين الجدد <b className="text-foreground">{MODES.find((m) => m.value === defaultMode)?.label}</b>
          </span>
          <span>الأدمن مش بيقفل الأوضاع</span>
        </div>
      </Panel>

      <Panel title="تعديلات على السمة" note="لو غيّرت قيمة بعد اختيار سمة">
        <div className="flex items-center justify-between text-xs font-semibold text-muted-foreground-strong">
          <span>
            السمة المختارة{" "}
            <b className="text-foreground">{active ? active.name : "مفيش — القيم معدّلة"}</b>
          </span>
          <span>الرجوع لقيم السمة الأصلية</span>
        </div>
        <button
          type="button"
          disabled={!active}
          onClick={() => {
            if (active) onApply(active);
          }}
          className="mt-2 text-xs font-extrabold text-primary-text underline underline-offset-[3px] disabled:opacity-50"
        >
          رجوع
        </button>
      </Panel>
    </div>
  );
}


function StackedSlider({
  label,
  value,
  min,
  max,
  step = 1,
  unit,
  onChange,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  unit: string;
  onChange: (value: number) => void;
}) {
  return (
    <div className="mb-2.5 last:mb-0">
      <div className="mb-1 text-xs font-semibold text-muted-foreground-strong">{label}</div>
      <div className="flex items-center gap-2">
        <span className="min-w-[38px] text-body font-extrabold tabular-nums text-foreground">
          <bdi dir="ltr">
            {value}
            {unit}
          </bdi>
        </span>
        <input
          type="range"
          min={min}
          max={max}
          step={step}
          value={value}
          aria-label={label}
          onChange={(event) => onChange(Number(event.target.value))}
          className="ds-range h-[22px] flex-1"
        />
      </div>
    </div>
  );
}

const FONT_SAMPLES = "فاتورة 1042 · شركة أولاد الشيخ";

const uploadedFonts: string[] = [];

/** True when the loaded face actually draws Arabic, not the fallback's boxes. */
function drawsArabic(family: string): boolean {
  if (typeof document === "undefined") return false;
  const sample = "ابتثجحخدذرزسشصضطظعغفقكلمنهوي";
  const canvas = document.createElement("canvas");
  const ctx = canvas.getContext("2d");
  if (!ctx) return false;
  const measure = (font: string) => {
    ctx.font = `16px ${font}`;
    return ctx.measureText(sample).width;
  };
  const withFace = measure(`"${family}", monospace`);
  const fallback = measure("monospace");
  return Math.abs(withFace - fallback) > 0.5;
}

export function TypePanel({
  draft,
  onChange,
}: {
  draft: EditorDraft;
  onChange: (patch: Partial<EditorDraft>) => void;
}) {
  const [uploadError, setUploadError] = useState<string | null>(null);
  const [uploadedName, setUploadedName] = useState<string | null>(null);
  const [families, setFamilies] = useState<string[]>(() => uploadedFonts.slice());

  const handleFontFile = async (file: File | undefined) => {
    setUploadError(null);
    if (!file) return;
    if (!/\.(ttf|otf|woff2?)$/i.test(file.name)) {
      setUploadError("الملف مش TTF أو OTF أو WOFF2");
      return;
    }
    if (file.size > 300 * 1024) {
      setUploadError("حجم الملف أكبر من 300KB");
      return;
    }
    const family = `NazraUpload-${Date.now()}`;
    try {
      const buffer = await file.arrayBuffer();
      const face = new FontFace(family, buffer);
      await face.load();
      document.fonts.add(face);
      if (!drawsArabic(family)) {
        setUploadError("الخط مش فيه حروف عربية — اترفض");
        return;
      }
      uploadedFonts.push(family);
      setFamilies(uploadedFonts.slice());
      setUploadedName(file.name);
      onChange({ fontFamily: family });
    } catch {
      setUploadError("الملف مش خط صالح");
    }
  };

  return (
    <div className="flex flex-col gap-2">
      <Panel title="الخط" note={`${editorFonts.length + families.length} عائلات عربية مجانية`}>
        <div className="flex flex-col gap-1.5">
          {[...editorFonts.map((font) => ({ value: font.value, label: font.label, meta: "وزنان" })), ...families.map((family) => ({ value: family, label: uploadedName ?? family, meta: "مرفوع" }))].map((font) => {
            const active = font.value === draft.fontFamily;
            return (
              <button
                key={font.value}
                type="button"
                aria-pressed={active}
                onClick={() => onChange({ fontFamily: font.value })}
                className={cn(
                  "flex flex-col items-start gap-0.5 rounded-md border px-2 py-1.5 text-start",
                  active
                    ? "border-primary ring-2 ring-primary/25"
                    : "border-border hover:border-primary/50",
                )}
              >
                <span className="text-xs font-extrabold text-foreground">{font.label}</span>
                <span className="text-body text-foreground" style={{ fontFamily: font.value }}>
                  {FONT_SAMPLES}
                </span>
                <span className="text-2xs text-muted-foreground">
                  {active ? "الحالي · " : ""}
                  {font.meta}
                </span>
              </button>
            );
          })}
        </div>
      </Panel>

      <Panel title="الوزن" note="الأوزان اللي الملف فيه بس">
        <OptionGroup
          label=""
          options={[
            { value: 400, label: "عادي 400" },
            { value: 600, label: "متوسط 600" },
            { value: 700, label: "عريض 700" },
          ]}
          value={draft.headingWeight}
          onChange={(headingWeight) => onChange({ headingWeight })}
        />
        <div className="mt-2 flex items-center justify-between text-xs font-semibold text-muted-foreground-strong">
          <span>
            العناوين <b className="text-foreground">{draft.headingWeight}</b>
          </span>
          <span>
            الجداول والنصوص <b className="text-foreground">400</b>
          </span>
        </div>
      </Panel>

      <Panel title="الأحجام" note="مقياس واحد في كل الشاشات">
        <StackedSlider
          label="حجم نص الجداول"
          value={draft.tableSize}
          min={12}
          max={18}
          unit="px"
          onChange={(tableSize) => onChange({ tableSize })}
        />
        <StackedSlider
          label="ارتفاع السطر"
          value={draft.lineHeight}
          min={1.4}
          max={2}
          step={0.05}
          unit=""
          onChange={(lineHeight) => onChange({ lineHeight })}
        />
        <div className="mt-2 flex items-center justify-between text-xs font-semibold text-muted-foreground-strong">
          <span>
            أقل مقاس مسموح <b className="text-foreground">12px</b>
          </span>
          <span>تحته العربي بيتعب</span>
        </div>
      </Panel>

      <Panel title="تحميل خط" note="ملف أو سحب">
        <label className="block cursor-pointer rounded-md border-2 border-dashed border-border-strong bg-surface-sunken px-3 py-2.5 text-center">
          <span className="block text-body font-extrabold text-foreground">ارفع ملف الخط</span>
          <span className="mt-0.5 block text-2xs text-muted-foreground">TTF أو OTF أو WOFF2 · سقف 300KB</span>
          <input
            type="file"
            accept=".ttf,.otf,.woff,.woff2"
            className="sr-only"
            onChange={(event) => void handleFontFile(event.target.files?.[0])}
          />
        </label>
        {uploadError ? (
          <p className="mt-2 text-xs font-bold text-destructive-text">{uploadError}</p>
        ) : null}
        <ul className="mt-2 flex flex-col gap-1.5 text-xs font-semibold text-muted-foreground-strong">
          <li className="flex items-start gap-1.5">
            <Check className="mt-0.5 h-3 w-3 shrink-0 text-success-text" aria-hidden="true" />
            <span>فحص الحروف العربية قبل القبول — خط ناقص الحروف بيتمنع</span>
          </li>
          <li className="flex items-start gap-1.5">
            <Check className="mt-0.5 h-3 w-3 shrink-0 text-success-text" aria-hidden="true" />
            <span>الوزن بيظهر قبل الحفظ، وكل خط بيبطّأ فتح النظام</span>
          </li>
          <li className="flex items-start gap-1.5">
            <Check className="mt-0.5 h-3 w-3 shrink-0 text-success-text" aria-hidden="true" />
            <span>تنبيه ترخيص: خطوط كتير مجانية للاستخدام الشخصي بس</span>
          </li>
        </ul>
        <div className="mt-2 flex items-center justify-between border-t border-border pt-2 text-xs font-bold text-muted-foreground-strong">
          <span>لو حصلت مشكلة في الخط الجديد</span>
          <button
            type="button"
            onClick={() => onChange({ fontFamily: "Cairo" })}
            className="text-primary-text underline underline-offset-[3px]"
          >
            رجوع لخط آمن
          </button>
        </div>
      </Panel>
    </div>
  );
}

const RADIUS_SCALE = [0, 4, 8, 12, 16, 20] as const;

/** The per-role radii are read-only: they come from the scale and never drift. */
const RADIUS_ROLES = [
  { label: "الجداول", value: 4 },
  { label: "الأزرار", value: 6 },
  { label: "الكروت", value: 8 },
  { label: "النوافذ", value: 12 },
] as const;

function RoleRow({ label, value }: { label: string; value: string }) {
  return (
    <div className="flex items-center justify-between border-b border-border py-1 text-xs font-semibold text-muted-foreground-strong last:border-b-0">
      <span>{label}</span>
      <b className="font-extrabold text-foreground" dir="ltr">
        {value}
      </b>
    </div>
  );
}

function Hint({ right, left }: { right: React.ReactNode; left: React.ReactNode }) {
  return (
    <div className="mt-2 flex items-center justify-between text-xs font-semibold text-muted-foreground-strong">
      <span>{right}</span>
      <span>{left}</span>
    </div>
  );
}

export function ShapePanel({
  draft,
  onChange,
}: {
  draft: EditorDraft;
  onChange: (patch: Partial<EditorDraft>) => void;
}) {
  return (
    <div className="flex flex-col gap-2">
      <Panel title="الانحناء" note="سلّم من التوكنز">
        <div className="flex gap-1.5">
          {RADIUS_SCALE.map((step) => {
            const active = draft.radius === step;
            return (
              <button
                key={step}
                type="button"
                aria-pressed={active}
                onClick={() => onChange({ radius: step })}
                style={{ borderRadius: step }}
                className={cn(
                  "flex h-[34px] flex-1 items-center justify-center border text-2xs font-bold",
                  active
                    ? "border-primary bg-primary-soft text-foreground ring-2 ring-primary/20"
                    : "border-border bg-surface-sunken text-muted-foreground-strong",
                )}
              >
                {step === 20 ? "كامل" : step}
              </button>
            );
          })}
        </div>
        <div className="mt-2">
          {RADIUS_ROLES.map((role) => (
            <RoleRow key={role.label} label={role.label} value={`${role.value}px`} />
          ))}
        </div>
        <Hint
          right={
            <>
              القيم الحالية للنظام <b className="text-foreground">12 · 4 · 6 · 8 · 12</b>
            </>
          }
          left="مفيش تغيير لحد ما تتغيّر"
        />
      </Panel>

      <Panel title="الكثافة" note={draft.density === "comfortable" ? "مريح — النظام الحالي" : "بيتغيّر"}>
        <OptionGroup
          label=""
          options={[
            { value: "compact", label: "مضغوط" },
            { value: "comfortable", label: "مريح" },
            { value: "wide", label: "واسع" },
          ]}
          value={draft.density}
          onChange={(density) => onChange({ density })}
        />
        <Hint
          right={
            <>
              ارتفاع الصف <b className="text-foreground">{draft.rowHeight}px</b>
            </>
          }
          left={
            <>
              حشو الجدول <b className="text-foreground">{draft.cellPadding}px</b>
            </>
          }
        />
      </Panel>

      <Panel title="المسافات" note="واحدة في كل الشاشات">
        <StackedSlider
          label="حشو الكارت"
          value={draft.cardPadding}
          min={8}
          max={24}
          unit="px"
          onChange={(cardPadding) => onChange({ cardPadding })}
        />
        <StackedSlider
          label="الفراغ بين العناصر"
          value={draft.gap}
          min={4}
          max={24}
          unit="px"
          onChange={(gap) => onChange({ gap })}
        />
        <Hint
          right={
            <>
              وحدة المسافة <b className="text-foreground">4px</b>
            </>
          }
          left={
            <>
              أقل مسافة مسموحة <b className="text-foreground">4px</b>
            </>
          }
        />
      </Panel>

      <Panel title="الحدود" note="حقول وجداول">
        <OptionGroup
          label=""
          options={[
            { value: 1, label: "1px" },
            { value: 2, label: "2px" },
          ]}
          value={draft.borderWidth}
          onChange={(borderWidth) => onChange({ borderWidth })}
        />
        <Hint
          right={
            <>
              الحالي <b className="text-foreground">{draft.borderWidth}px</b>
            </>
          }
          left={
            <>
              الحد لازم يبان <b className="text-foreground">3:1</b>
            </>
          }
        />
      </Panel>

      <Panel title="الظلال" note="الكروت والنوافذ">
        <OptionGroup
          label=""
          options={[
            { value: "none", label: "بلا" },
            { value: "soft", label: "خفيف" },
            { value: "medium", label: "متوسط" },
          ]}
          value={draft.shadow}
          onChange={(shadow) => onChange({ shadow })}
        />
        <Hint right={<>الحالي <b className="text-foreground">خفيف</b></>} left="النوافذ أعلى من الكروت" />
      </Panel>

      <Panel title="أقصى عرض" note="للشاشات الكبيرة">
        <OptionGroup
          label=""
          options={[
            { value: 1280, label: "1280" },
            { value: 1440, label: "1440" },
            { value: 1600, label: "1600" },
          ]}
          value={draft.maxWidth}
          onChange={(maxWidth) => onChange({ maxWidth })}
        />
        <Hint
          right={
            <>
              الحالي <b className="text-foreground">{draft.maxWidth}px</b>
            </>
          }
          left="تحته الشاشة بتتمدد"
        />
      </Panel>
    </div>
  );
}

