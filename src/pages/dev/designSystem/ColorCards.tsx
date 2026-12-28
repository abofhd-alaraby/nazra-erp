/**
 * The colour editor's right column — the four cards of the approved v13 design.
 *
 * Everything here is a view of the draft in memory: no card writes to the
 * database, and nothing changes a colour on the user's behalf. The contrast
 * card reports; it never edits.
 */
import { useEffect, useRef, useState } from "react";
import { Check, Code2, Copy, Image as ImageIcon, Pipette } from "@/ui/icons";
import { cn } from "@/lib/utils";
import { neutralRamps, rampByKey, type RampKey } from "@/ui/tokens/neutralRamps";
import { contrastRatio, hexToHsl, hslToHex, nearestReadable, type Hsl } from "./colorMath";
import type { ContrastSummary } from "./useContrastSummary";

export type PreviewMode = "light" | "dark" | "hc";
export type ContrastTarget = "aa" | "aaa";

const TARGET_RATIO: Record<ContrastTarget, number> = { aa: 4.5, aaa: 7 };

interface CardProps {
  title: string;
  note: string;
  children?: React.ReactNode;
}

function Card({ title, note, children }: CardProps) {
  return (
    <section className="rounded-lg border border-border bg-card px-4 py-[10px] shadow-sm">
      <div className="mb-[10px] flex items-center justify-between gap-2">
        <h3 className="text-sm font-extrabold text-foreground">{title}</h3>
        <p className="text-xs font-semibold leading-[1.45] text-muted-foreground-strong">{note}</p>
      </div>
      {children}
    </section>
  );
}

interface ColorCardsProps {
  seed: Hsl;
  onSeed: (next: Hsl) => void;
  ramp: RampKey;
  onRamp: (key: RampKey) => void;
  mode: PreviewMode;
  target: ContrastTarget;
  onTarget: (target: ContrastTarget) => void;
  summary: ContrastSummary;
  onOpenVerify: () => void;
  onLogo: (file: File | undefined) => void;
  logoBusy: boolean;
}

export function ColorCards({
  seed,
  onSeed,
  ramp,
  onRamp,
  mode,
  target,
  onTarget,
  summary,
  onOpenVerify,
  onLogo,
  logoBusy,
}: ColorCardsProps) {
  const [copied, setCopied] = useState(false);
  const [method, setMethod] = useState<"code" | "eyedropper" | "image">("code");
  const canPickFromScreen = typeof window !== "undefined" && "EyeDropper" in window;
  const fileRef = useRef<HTMLInputElement>(null);
  const timer = useRef<number | undefined>(undefined);
  const hex = hslToHex(seed);
  const activeRamp = rampByKey(ramp);
  const readoutMode = mode === "dark" ? "dark" : "light";

  useEffect(() => () => window.clearTimeout(timer.current), []);

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(hex);
    } catch {
      return;
    }
    setCopied(true);
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setCopied(false), 1600);
  };

  const pickFromScreen = async () => {
    const EyeDropper = (window as unknown as { EyeDropper?: new () => { open: () => Promise<{ sRGBHex: string }> } })
      .EyeDropper;
    if (!EyeDropper) return;
    try {
      const result = await new EyeDropper().open();
      setMethod("eyedropper");
      const parsed = hexToHsl(result.sRGBHex);
      if (parsed) onSeed(parsed);
    } catch {
      /* the user closed the picker */
    }
  };

  const setHue = (h: number) => onSeed({ ...seed, h });
  const setSat = (s: number) => onSeed({ ...seed, s });
  const setLight = (l: number) => onSeed({ ...seed, l });

  const ratio = TARGET_RATIO[target];
  // The gate the migration enforces is white text on the brand colour, so that
  // is the pair measured here. When it fails, the card offers the nearest
  // darker shade that passes — a refusal with no way out is a dead end.
  const whiteOnBrand = contrastRatio(hex, "#FFFFFF");
  const suggestion = whiteOnBrand < 4.5 ? nearestReadable(seed) : null;
  const suggestionHex = suggestion ? hslToHex(suggestion) : null;

  return (
    <div className="flex flex-col gap-[5px]">
      <Card title="لون الشركة" note="البذرة اللي منها بيتولّد كل حاجة">
        <div className="flex items-center gap-[10px]">
          <span
            className="h-[50px] w-[50px] shrink-0 rounded-lg border border-border-strong/50"
            style={{ background: `hsl(${seed.h} ${seed.s}% ${seed.l}%)` }}
          />
          <div className="flex h-11 flex-1 items-center justify-between rounded-md border border-input bg-surface-sunken/40 px-3">
            <b className="text-sm font-extrabold tracking-[0.3px] text-foreground">
              <bdi dir="ltr">{hex}</bdi>
            </b>
            <span className="text-xs font-bold text-muted-foreground-strong">HEX</span>
          </div>
          <button
            type="button"
            onClick={copy}
            className={cn(
              "flex h-11 shrink-0 items-center gap-[5px] rounded-md border px-3 text-xs font-extrabold",
              copied
                ? "border-success/45 bg-card text-success-text"
                : "border-border bg-card text-muted-foreground-strong hover:bg-muted",
            )}
          >
            {copied ? <Check className="h-[13px] w-[13px]" /> : <Copy className="h-[13px] w-[13px]" />}
            <span>{copied ? "اتنسخ" : "نسخ"}</span>
          </button>
        </div>

        <div className={cn("mt-[10px] grid gap-1.5", canPickFromScreen ? "grid-cols-3" : "grid-cols-2")}>
          <button
            type="button"
            onClick={() => setMethod("code")}
            aria-pressed={method === "code"}
            className={cn(
              "flex h-[34px] items-center justify-center gap-1.5 rounded-md border text-xs font-bold",
              method === "code"
                ? "border-primary/35 bg-primary-soft text-primary-text"
                : "border-border bg-card text-foreground hover:bg-muted",
            )}
          >
            <Code2 className="h-[13px] w-[13px]" />
            كود
          </button>
          {canPickFromScreen ? (
            <button
              type="button"
              onClick={pickFromScreen}
              aria-pressed={method === "eyedropper"}
              className={cn(
                "flex h-[34px] items-center justify-center gap-1.5 rounded-md border text-xs font-bold",
                method === "eyedropper"
                  ? "border-primary/35 bg-primary-soft text-primary-text"
                  : "border-border bg-card text-foreground hover:bg-muted",
              )}
            >
              <Pipette className="h-[13px] w-[13px]" />
              قطّارة
            </button>
          ) : null}
          <button
            type="button"
            onClick={() => {
              setMethod("image");
              fileRef.current?.click();
            }}
            aria-pressed={method === "image"}
            className={cn(
              "flex h-[34px] items-center justify-center gap-1.5 rounded-md border text-xs font-bold",
              method === "image"
                ? "border-primary/35 bg-primary-soft text-primary-text"
                : "border-border bg-card text-foreground hover:bg-muted",
            )}
          >
            <ImageIcon className="h-[13px] w-[13px]" />
            {logoBusy ? "بيقرأ…" : "من صورة"}
          </button>
          <input
            ref={fileRef}
            type="file"
            accept="image/*"
            className="hidden"
            onChange={(event) => onLogo(event.target.files?.[0])}
          />
        </div>

        <div className="mt-[10px] flex flex-col gap-[9px] border-t border-border pt-[10px]">
          <SliderLine label="التدرج" track="hue" value={seed.h} min={0} max={360} unit="°" onChange={setHue} />
          <SliderLine label="التشبع" track="sat" value={seed.s} min={0} max={100} unit="%" onChange={setSat} />
          <SliderLine label="الإضاءة" track="light" value={seed.l} min={0} max={100} unit="%" onChange={setLight} />
        </div>

        {suggestion && suggestionHex ? (
          <div className="mt-[9px] rounded-md border border-warning/45 bg-warning/5 px-2.5 py-[7px]">
            <p className="text-xs font-bold text-warning-text">
              النص الأبيض على اللون ده نسبته{" "}
              <bdi dir="ltr" className="tabular-nums">
                {whiteOnBrand.toFixed(2)}
              </bdi>{" "}
              — أقل من 4.5، فالنشر هيرفضه
            </p>
            <div className="mt-1.5 flex items-center justify-between gap-2">
              <span className="flex min-w-0 items-center gap-1.5 text-xs font-semibold text-foreground">
                أقرب درجة بتعدّي
                <span
                  className="h-3.5 w-3.5 shrink-0 rounded-sm border border-border"
                  style={{ background: suggestionHex }}
                />
                <bdi dir="ltr">{suggestionHex}</bdi>
                <bdi dir="ltr" className="tabular-nums text-muted-foreground-strong">
                  {contrastRatio(suggestionHex, "#FFFFFF").toFixed(2)}
                </bdi>
              </span>
              <button
                type="button"
                onClick={() => onSeed(suggestion)}
                className="h-7 shrink-0 rounded-md border border-border bg-card px-2.5 text-xs font-bold text-foreground hover:bg-muted"
              >
                استخدمها
              </button>
            </div>
          </div>
        ) : null}

        <div className="mt-[11px] border-t border-border pt-[9px]">
          <p className="mb-[7px] text-xs font-bold text-muted-foreground-strong">مشتقة من لون الشركة، وكل درجة استخدامها تحت</p>
          <div className="flex h-[14px] overflow-hidden rounded-sm">
            <div className="flex-1 bg-primary-soft" />
            <div className="flex-1 border-s border-card bg-primary" />
            <div className="flex-1 border-s border-card bg-primary-text" />
          </div>
          <div className="mt-[5px] flex">
            {[
              { label: "خلفية", value: "96%" },
              { label: "زر", value: `${seed.l}%` },
              { label: "نص", value: "40%" },
            ].map((item) => (
              <span key={item.label} className="flex-1 text-center text-xs font-bold text-muted-foreground-strong">
                {item.label}{" "}
                <b className="text-foreground">
                  <bdi dir="ltr" className="tabular-nums">
                    {item.value}
                  </bdi>
                </b>
              </span>
            ))}
          </div>
        </div>
      </Card>

      <Card title="لون المحايد" note="سلم محايد موثّق">
        <div className="flex flex-col gap-px">
          {neutralRamps.map((item) => {
            const active = item.key === ramp;
            return (
              <button
                key={item.key}
                type="button"
                aria-pressed={active}
                onClick={() => onRamp(item.key)}
                className={cn(
                  "flex items-start gap-[9px] rounded-sm border px-[7px] py-[5px] text-start",
                  active ? "border-primary/45 bg-primary-soft/45" : "border-transparent hover:bg-muted/40",
                )}
              >
                <span className="flex w-[58px] shrink-0 flex-col leading-[1.05]">
                  <b className="text-xs font-extrabold text-foreground">{item.label}</b>
                  <i className="text-end text-xs font-semibold not-italic text-muted-foreground-strong" dir="ltr">
                    {item.latin}
                  </i>
                </span>
                <span className="min-w-0 flex-1">
                  <span className="flex h-[18px] overflow-hidden rounded-sm border border-border">
                    {item.steps.map((step) => (
                      <span key={step.role} className="flex-1" style={{ background: `hsl(${step.hsl})` }} />
                    ))}
                  </span>
                  <span className="mt-[3px] flex">
                    {item.steps.map((step) => (
                      <span
                        key={step.role}
                        className="flex-1 whitespace-nowrap text-center text-xs font-semibold text-muted-foreground-strong"
                      >
                        {step.role}
                      </span>
                    ))}
                  </span>
                </span>
              </button>
            );
          })}
        </div>

        <div className="mt-[9px] flex gap-2">
          {[
            { label: "الخلفية", hex: activeRamp.readout[readoutMode].bg, fill: activeRamp.preview[readoutMode]["--background"] },
            { label: "الحدود", hex: activeRamp.readout[readoutMode].border, fill: activeRamp.preview[readoutMode]["--border"] },
          ].map((item) => (
            <div key={item.label} className="min-w-0 flex-1">
              <b className="mb-1 block text-xs font-extrabold text-foreground">{item.label}</b>
              <div className="flex h-8 items-center gap-2 rounded-sm border border-input bg-surface-sunken/40 px-2">
                <span
                  aria-hidden="true"
                  className="h-4 w-4 shrink-0 rounded-sm ring-1 ring-inset ring-border"
                  style={{ background: `hsl(${item.fill})` }}
                />
                <span className="select-all text-xs font-bold tabular-nums text-foreground">
                  <bdi dir="ltr">{item.hex}</bdi>
                </span>
              </div>
            </div>
          ))}
        </div>
      </Card>

      <Card title="حد التباين المطلوب" note="بينبّه، مش بيعدّل">
        <div className="grid grid-cols-2 gap-1.5">
          {(
            [
              { key: "aa" as const, label: "AA", ratio: "4.5:1" },
              { key: "aaa" as const, label: "AAA", ratio: "7:1" },
            ]
          ).map((option) => {
            const active = target === option.key;
            return (
              <button
                key={option.key}
                type="button"
                aria-pressed={active}
                onClick={() => onTarget(option.key)}
                className={cn(
                  "flex h-12 flex-col items-center justify-center gap-px rounded-md border",
                  active ? "border-primary bg-primary-soft" : "border-border bg-card hover:bg-muted/40",
                )}
              >
                <b className={cn("text-body font-extrabold", active ? "text-primary-text" : "text-foreground")}>
                  {option.label}
                </b>
                <i
                  className={cn(
                    "text-xs font-bold not-italic tabular-nums",
                    active ? "text-primary-text" : "text-muted-foreground-strong",
                  )}
                >
                  <bdi dir="ltr">{option.ratio}</bdi>
                </i>
              </button>
            );
          })}
        </div>
        <div className="mt-[10px] flex justify-between gap-2 text-xs font-semibold text-muted-foreground-strong">
          <span>
            النص الصغير{" "}
            <b className="text-foreground">
              <bdi dir="ltr" className="tabular-nums">
                4.5:1
              </bdi>
            </b>
          </span>
          <span>
            الحدود والأيقونات{" "}
            <b className="text-foreground">
              <bdi dir="ltr" className="tabular-nums">
                3:1
              </bdi>
            </b>
          </span>
        </div>
        <div className="mt-2 flex items-center justify-between gap-2 border-t border-border/60 pt-[7px] text-xs font-bold text-muted-foreground-strong">
          <span>
            {summary.under > 0 ? (
              <>
                <b className="text-foreground tabular-nums">{summary.under}</b> عنصر تحت{" "}
                <bdi dir="ltr" className="tabular-nums">{ratio}:1</bdi>
              </>
            ) : (
              <>
                كل النصوص الظاهرة على الصفحة فوق الحد — أقلها{" "}
                <b className="text-foreground">
                  <bdi dir="ltr" className="tabular-nums">
                    {summary.min}:1
                  </bdi>
                </b>
              </>
            )}
          </span>
          <button
            type="button"
            onClick={onOpenVerify}
            className="whitespace-nowrap text-xs font-extrabold text-primary-text underline underline-offset-[3px]"
          >
            افتح التحقق
          </button>
        </div>
      </Card>

      <section className="flex flex-1 flex-col rounded-lg border border-border bg-card px-4 py-[10px] shadow-sm">
        <div className="mb-[10px] flex items-center justify-between gap-2">
          <h3 className="text-sm font-extrabold text-foreground">نطاق تطبيق الثيم</h3>
          <span className="rounded-sm bg-primary-soft px-2 py-0.5 text-xs font-bold text-primary-text">معاينة فقط</span>
        </div>
        <p className="text-xs font-semibold leading-[1.6] text-muted-foreground-strong">
          الصفحة دي بتعرض شكل الثيم على شاشات حقيقية. مفيش تطبيق على مستخدمي الشركة ومفيش حفظ من هنا.
        </p>
        <dl className="mt-auto flex flex-col gap-1 pt-3 text-xs">
          <div className="flex items-baseline justify-between gap-2 border-t border-border pt-2">
            <dt className="font-bold text-muted-foreground-strong">التطبيق على الشركة</dt>
            <dd className="font-extrabold text-foreground">مع بند الحفظ، مش من هنا</dd>
          </div>
          <div className="flex items-baseline justify-between gap-2">
            <dt className="font-bold text-muted-foreground-strong">تغيير الوضع للموظف</dt>
            <dd className="font-extrabold text-foreground">شاشة الصلاحيات</dd>
          </div>
        </dl>
      </section>
    </div>
  );
}

function SliderLine({
  label,
  track,
  value,
  min,
  max,
  unit,
  onChange,
}: {
  label: string;
  track: "hue" | "sat" | "light";
  value: number;
  min: number;
  max: number;
  unit: string;
  onChange: (value: number) => void;
}) {
  return (
    <div className="grid grid-cols-[50px_1fr_54px] items-center gap-[9px]">
      <span className="text-xs font-bold text-muted-foreground-strong">{label}</span>
      <input
        type="range"
        min={min}
        max={max}
        value={value}
        onChange={(event) => onChange(Number(event.target.value))}
        className={cn(
          "ds-range h-[22px] w-full",
          track === "hue" && "ds-range-hue",
          track === "sat" && "ds-range-sat",
          track === "light" && "ds-range-lig",
        )}
        aria-label={label}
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
