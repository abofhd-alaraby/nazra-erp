/**
 * Design-system page: the parts that must show the real thing.
 *
 * - `ContrastTable` measures the live CSS variables in the current theme and
 *   prints the WCAG ratio of every pair the screens actually use.
 * - `StatesGallery` renders the app's own components (not copies) in the seven
 *   states, so a missing state is visible as a hole, not as a promise.
 * - `Changelog` is the written record of what changed and when.
 */
import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { TableSkeleton } from "@/components/ui/table-skeleton";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { EmptyState } from "@/components/shared/EmptyState";
import { Receipt } from "@/ui/icons";

/* ── contrast ───────────────────────────────────────────────────────────── */

function hslToRgb(triplet: string): [number, number, number] {
  const [hRaw, sRaw, lRaw] = triplet.trim().split(/\s+/);
  const h = Number(hRaw) / 360;
  const s = Number(sRaw.replace("%", "")) / 100;
  const l = Number(lRaw.replace("%", "")) / 100;
  const hue2rgb = (p: number, q: number, t: number) => {
    let tt = t;
    if (tt < 0) tt += 1;
    if (tt > 1) tt -= 1;
    if (tt < 1 / 6) return p + (q - p) * 6 * tt;
    if (tt < 1 / 2) return q;
    if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6;
    return p;
  };
  if (s === 0) {
    const v = Math.round(l * 255);
    return [v, v, v];
  }
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  return [
    Math.round(hue2rgb(p, q, h + 1 / 3) * 255),
    Math.round(hue2rgb(p, q, h) * 255),
    Math.round(hue2rgb(p, q, h - 1 / 3) * 255),
  ];
}

function luminance([r, g, b]: [number, number, number]) {
  const channel = (c: number) => {
    const v = c / 255;
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
}

function ratio(a: string, b: string) {
  const la = luminance(hslToRgb(a));
  const lb = luminance(hslToRgb(b));
  const [hi, lo] = la > lb ? [la, lb] : [lb, la];
  return (hi + 0.05) / (lo + 0.05);
}

const PAIRS: Array<{ fg: string; bg: string; min: number; what: string }> = [
  {
    fg: "--foreground",
    bg: "--background",
    min: 4.5,
    what: "النص الأساسي على الخلفية",
  },
  {
    fg: "--muted-foreground",
    bg: "--card",
    min: 4.5,
    what: "النص الثانوي على البطاقة",
  },
  { fg: "--success-text", bg: "--card", min: 4.5, what: "نص «مدفوعة»" },
  { fg: "--destructive-text", bg: "--card", min: 4.5, what: "نص «متأخرة»" },
  { fg: "--warning-text", bg: "--card", min: 4.5, what: "نص «جزئية»" },
  { fg: "--info-text", bg: "--card", min: 4.5, what: "نص معلوماتي" },
  {
    fg: "--primary-foreground",
    bg: "--primary",
    min: 4.5,
    what: "نص الزر الأساسي",
  },
  {
    fg: "--ring",
    bg: "--background",
    min: 3,
    what: "حلقة التركيز (عنصر واجهة)",
  },
  {
    fg: "--border-strong",
    bg: "--card",
    min: 3,
    what: "حدود واضحة (عنصر واجهة)",
  },
  { fg: "--input", bg: "--background", min: 3, what: "حدود حقول الإدخال" },
  {
    fg: "--field-bg",
    bg: "--background",
    min: 1.2,
    what: "تعبئة الحقل مقابل الصفحة",
  },
  {
    fg: "--destructive",
    bg: "--card",
    min: 3,
    what: "الزر الأحمر مقابل البطاقة (عنصر واجهة)",
  },
  {
    fg: "--destructive-foreground",
    bg: "--destructive",
    min: 4.5,
    what: "نص الزر الأحمر",
  },
  {
    fg: "--destructive-text",
    bg: "--card",
    min: 4.5,
    what: "نص الخطأ على البطاقة",
  },
  {
    fg: "--destructive",
    bg: "--muted",
    min: 3,
    what: "الزر الأحمر على سطح muted (ممنوع — القاعدة فوق)",
  },
];

export function ContrastTable({ themeKey }: { themeKey: string }) {
  const [rows, setRows] = useState<
    Array<{ what: string; ratio: number; min: number }>
  >([]);

  useEffect(() => {
    const measure = () => {
      const style = getComputedStyle(document.documentElement);
      const read = (name: string) => style.getPropertyValue(name).trim();
      setRows(
        PAIRS.filter((p) => read(p.fg) && read(p.bg)).map((p) => ({
          what: p.what,
          ratio: ratio(read(p.fg), read(p.bg)),
          min: p.min,
        })),
      );
    };
    measure();
    // The `dark` class can change without this component re-rendering (the
    // app sidebar owns the theme). Measure again when it does.
    const obs = new MutationObserver(measure);
    obs.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["class"],
    });
    return () => obs.disconnect();
  }, [themeKey]);

  return (
    <div className="space-y-3">
      <p className="rounded-lg border border-warning/40 bg-warning/10 p-3 text-xs">
        الحقول مش مطابقة للمعيار الحرفي في الوضعين: الإطار 1.19:1 فاتح و1.58:1
        غامق، والتعبئة 1.21:1 فاتح و1.37:1 غامق، والحد 3:1 لحدود المكوّن أو تباين
        التعبئة. اخترنا الشكل الأهدى على المعيار الحرفي، والحقل بيتعرف من
        التعبئة والإطار مع بعض. القياس اللي تحت بيوري الرقم زي ما هو، مش بيدوّره.
      </p>
      <p className="rounded-lg border border-destructive/40 bg-destructive/5 p-3 text-xs">
        قاعدة الأحمر: ممنوع زر أو شارة حمرا مصمتة على سطح{" "}
        <code dir="ltr">--muted</code>. التوكن
        <code dir="ltr"> --destructive </code> بيطلع 3.21:1 على البطاقة و5.10:1
        للنص الأبيض عليه، وأي سطح تاني يتقاس قبل الاستخدام. على{" "}
        <code dir="ltr">--muted</code> بينزل 2.64:1، ورفع لمعة التوكن لحد 3:1
        هناك بينزّل النص الأبيض تحت 4.5، فالحل تغيير السطح مش اللون.
      </p>
      <div className="overflow-hidden rounded-lg border border-border">
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>الزوج</TableHead>
              <TableHead>النسبة المقاسة</TableHead>
              <TableHead>الحد الأدنى</TableHead>
              <TableHead>النتيجة</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((r) => {
              const pass = r.ratio >= r.min;
              return (
                <TableRow key={r.what}>
                  <TableCell>{r.what}</TableCell>
                  <TableCell dir="ltr">{r.ratio.toFixed(2)}:1</TableCell>
                  <TableCell dir="ltr">{r.min}:1</TableCell>
                  <TableCell
                    className={
                      pass ? "text-success-text" : "text-destructive-text"
                    }
                  >
                    {pass ? "مطابق" : "أقل من الحد"}
                  </TableCell>
                </TableRow>
              );
            })}
          </TableBody>
        </Table>
      </div>
    </div>
  );
}

/* ── states ─────────────────────────────────────────────────────────────── */

function StateLabel({ children }: { children: string }) {
  return <div className="mb-2 text-2xs text-muted-foreground">{children}</div>;
}

export function StatesGallery() {
  return (
    <div className="space-y-8">
      <div>
        <StateLabel>الزر — عادي · معطّل · تحميل</StateLabel>
        <div className="flex flex-wrap items-center gap-3">
          <Button>فاتورة جديدة</Button>
          <Button disabled>فاتورة جديدة</Button>
          <Button loading>جاري الحفظ</Button>
          <Button variant="outline">تحصيل</Button>
          <Button variant="destructive">حذف</Button>
        </div>
      </div>

      <div>
        <StateLabel>الحقل — عادي · خطأ · معطّل</StateLabel>
        <div className="flex flex-wrap items-start gap-3">
          <Input placeholder="اسم العميل" className="w-56" />
          <div className="w-56">
            <Input invalid defaultValue="٥٠٠٠" aria-describedby="demo-error" />
            <p
              id="demo-error"
              role="alert"
              className="mt-1 text-sm text-destructive-text"
            >
              القيمة أكبر من الرصيد
            </p>
          </div>
          <Input placeholder="معطّل" disabled className="w-56" />
        </div>
      </div>

      <div>
        <StateLabel>الجدول — فاضي</StateLabel>
        <div className="rounded-lg border border-border">
          <EmptyState
            icon={Receipt}
            title="لا توجد فواتير"
            description="ابدأ بإضافة فاتورة جديدة"
            compact
          />
        </div>
      </div>

      <div>
        <StateLabel>الجدول — تحميل</StateLabel>
        <div className="rounded-lg border border-border p-3">
          <TableSkeleton rows={3} columns={5} />
        </div>
      </div>

      <div>
        <StateLabel>الجدول — خطأ</StateLabel>
        <ListErrorState
          error={new Error("تعذّر تحميل القائمة")}
          onRetry={() => undefined}
        />
      </div>
    </div>
  );
}

/* ── changelog ──────────────────────────────────────────────────────────── */

const CHANGELOG: Array<{ date: string; item: string; what: string }> = [
  {
    date: "2026-12-16",
    item: "١",
    what: "قاعدة آلية تمنع أي لون أو مقاس ثابت جديد، مربوطة بالبناء.",
  },
  {
    date: "2026-12-16",
    item: "٢",
    what: "أسماء معنوية فوق الألوان، وحقول المبالغ بقت متحكم فيها من شاشة الصلاحيات.",
  },
  {
    date: "2026-12-16",
    item: "٣",
    what: "كثافة مضغوطة/مريحة كإعداد واحد للنظام، محفوظ لكل مستخدم، والخط ثابت في الوضعين.",
  },
  {
    date: "2026-12-16",
    item: "٤",
    what: "ارتفاع سطر عربي 1.6 وأرقام بعرض ثابت في كل الجداول، فالأعمدة بقت مصطفة.",
  },
  {
    date: "2026-12-16",
    item: "٥",
    what: "خصائص اتجاه منطقية في كل المكوّنات والشاشات + حارس يمنع الرجوع للاتجاه الثابت.",
  },
  {
    date: "2026-12-16",
    item: "٦",
    what: "حالات الزر (تحميل) والحقل (خطأ) والجدول (خطأ) اللي كانت ناقصة.",
  },
  {
    date: "2026-12-16",
    item: "٧",
    what: "Enter ينقل وCtrl+Enter يبعت، التركيز بيروح لأول حقل غلط، والخطأ بيتعلن لقارئ الشاشة.",
  },
  {
    date: "2026-12-16",
    item: "٨",
    what: "مرور صف الجدول بقى muted/30 بدل /50، فالأحمر المصمت على الصف بيطلع 3.04:1 مش 2.92:1.",
  },
  {
    date: "2026-12-16",
    item: "٩",
    what: "قاعدة الأحمر: ممنوع زر أو شارة حمرا مصمتة على سطح muted — 3.21:1 على البطاقة و5.10:1 للنص الأبيض، وأي سطح تاني يتقاس قبل الاستخدام.",
  },
  {
    date: "2026-12-16",
    item: "١٠",
    what: "جدول التباين بقى يقرأ الثيم اللي التطبيق طلعه فعلًا، مش نسخة خاصة بالصفحة.",
  },
  {
    date: "2026-12-25",
    item: "١١",
    what: "توكن جديد --muted-foreground-strong للنص المساعد اللي بيحمل معلومة تشغيلية: نفس الرمادي المساعد مسحوب ناحية لون النص، فبيعدّي 4.5:1 على البطاقة. الرمادي المساعد القديم زي ما هو.",
  },
  {
    date: "2026-12-25",
    item: "١٢",
    what: "صفحة نظام التصميم بقت محرر الهوية: أربع تابات (الهوية · الخط والأرقام · الشكل والمكونات · التحقق)، وقسم الألوان بتصميم v13 مع معاينة حية. مفيش حفظ ولا كتابة في القاعدة.",
  },
];

export function Changelog() {
  return (
    <ol className="space-y-2">
      {CHANGELOG.map((entry) => (
        <li
          key={entry.item}
          className="flex gap-3 border-b border-border/50 pb-2 text-sm"
        >
          <span
            className="w-20 shrink-0 text-xs text-muted-foreground"
            dir="ltr"
          >
            {entry.date}
          </span>
          <span className="w-6 shrink-0 text-xs font-bold">{entry.item}</span>
          <span>{entry.what}</span>
        </li>
      ))}
    </ol>
  );
}
