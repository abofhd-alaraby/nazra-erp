import { Check } from "@/ui/icons";
import { contrastWhite, type ThemePalette } from "@/lib/themeManager";
import { contrastRatio, mixHex, nearestAcceptable } from "./contrast";
import { densityLabel, fieldLabels, type AppearanceDraft } from "./draft";
import { Hex } from "./controls";

interface AppearancePreviewProps {
  draft: AppearanceDraft;
  palette: ThemePalette;
  dirty: string[];
  lastSavedAt: string;
  onApplySuggestion: (hex: string) => void;
}

const rows = [
  { name: "رخام كرارة 60×60", qty: 24, price: "175.00", total: "4,200.00" },
  { name: "تركيب وتربيع", qty: 1, price: "0.00", total: "0.00" },
];

const invoiceList = [
  { id: "INV-1042", total: "4,788.00", status: "مدفوعة", tone: "success" },
  { id: "INV-1041", total: "12,300.00", status: "معلّقة", tone: "warning" },
  { id: "INV-1040", total: "960.00", status: "متأخرة", tone: "destructive" },
];

function statusClass(tone: string): string {
  if (tone === "success")
    return "rounded-full bg-success/15 px-1.5 py-0.5 text-[9px] text-success-text";
  if (tone === "warning")
    return "rounded-full bg-warning/15 px-1.5 py-0.5 text-[9px] text-warning-text";
  return "rounded-full bg-destructive/10 px-1.5 py-0.5 text-[9px] text-destructive-text";
}

function InvoiceMini() {
  return (
    <div className="rounded-lg border border-border bg-card p-2">
      <div className="flex items-center justify-between">
        <span className="text-xs font-semibold text-foreground">
          فاتورة جديدة
        </span>
        <span className="rounded-full bg-warning/15 px-1.5 py-0.5 text-[9px] font-medium text-warning-text">
          مسودة
        </span>
      </div>
      <div className="mt-1.5 grid grid-cols-3 gap-1">
        {[
          { label: "العميل", value: "شركة النيل للتجارة" },
          { label: "التاريخ", value: "17/12/2026" },
          { label: "الرقم", value: "INV-1042" },
        ].map((field) => (
          <div
            key={field.label}
            className="rounded border border-border px-1 py-0.5"
          >
            <span className="block text-[9px] text-muted-foreground">
              {field.label}
            </span>
            <span className="block truncate text-[10px] font-medium text-foreground">
              {field.value}
            </span>
          </div>
        ))}
      </div>
      <table className="mt-1.5 w-full text-[10px]">
        <thead>
          <tr className="text-muted-foreground">
            <th className="py-0.5 text-start font-medium">الصنف</th>
            <th className="py-0.5 text-end font-medium">الكمية</th>
            <th className="py-0.5 text-end font-medium">السعر</th>
            <th className="py-0.5 text-end font-medium">الإجمالي</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr
              key={row.name}
              className="border-t border-border text-foreground"
            >
              <td className="py-0.5 text-start">{row.name}</td>
              <td className="py-0.5 text-end tabular-nums">{row.qty}</td>
              <td className="py-0.5 text-end tabular-nums">{row.price}</td>
              <td className="py-0.5 text-end tabular-nums">{row.total}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="mt-1.5 flex items-center justify-between border-t border-border pt-1">
        <span className="text-[10px] text-muted-foreground">الإجمالي</span>
        <span className="text-xs font-bold tabular-nums text-foreground">
          4,788.00 ج.م
        </span>
      </div>
      <div className="mt-1.5 flex gap-1">
        <span className="rounded bg-primary px-2 py-0.5 text-[10px] font-medium text-primary-foreground">
          حفظ
        </span>
        <span className="rounded border border-border px-2 py-0.5 text-[10px] text-muted-foreground">
          إلغاء
        </span>
      </div>
    </div>
  );
}

function PrintSheet({ scale }: { scale: number }) {
  return (
    <div className="rounded border border-border bg-card p-2 shadow-sm">
      <div className="flex items-start justify-between border-b border-border pb-1">
        <div>
          <span className="block text-[9px] font-bold text-foreground">
            شركة النيل للتجارة
          </span>
          <span className="block text-[8px] text-muted-foreground">
            الرقم الضريبي 512-345-678
          </span>
          <span className="block text-[8px] text-muted-foreground">
            القاهرة — مدينة نصر · 0100 000 0000
          </span>
        </div>
        <div className="text-end">
          <span className="block text-[9px] font-semibold text-primary">
            فاتورة ضريبية
          </span>
          <span className="block text-[8px] tabular-nums text-muted-foreground">
            INV-1042
          </span>
          <span className="block text-[8px] tabular-nums text-muted-foreground">
            17/12/2026
          </span>
        </div>
      </div>
      <div className="mt-1 flex items-center justify-between text-[8px] text-muted-foreground">
        <span>العميل: شركة النيل للتجارة — القاهرة</span>
        <span className="tabular-nums">الاستحقاق: 31/12/2026</span>
      </div>
      <table className="mt-1 w-full text-[8px]">
        <thead>
          <tr className="text-muted-foreground">
            <th className="py-0.5 text-start font-medium">الصنف</th>
            <th className="py-0.5 text-end font-medium">الكمية</th>
            <th className="py-0.5 text-end font-medium">السعر</th>
            <th className="py-0.5 text-end font-medium">الإجمالي</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr
              key={row.name}
              className="border-t border-border text-foreground"
            >
              <td className="py-0.5 text-start">{row.name}</td>
              <td className="py-0.5 text-end tabular-nums">{row.qty}</td>
              <td className="py-0.5 text-end tabular-nums">{row.price}</td>
              <td className="py-0.5 text-end tabular-nums">{row.total}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="mt-1 ms-auto w-1/2 space-y-0.5 border-t border-border pt-1 text-[8px]">
        <div className="flex justify-between text-muted-foreground">
          <span>قبل الضريبة</span>
          <span className="tabular-nums">4,200.00</span>
        </div>
        <div className="flex justify-between text-muted-foreground">
          <span>ضريبة 14%</span>
          <span className="tabular-nums">588.00</span>
        </div>
        <div className="flex justify-between font-semibold text-foreground">
          <span>الإجمالي</span>
          <span className="tabular-nums">4,788.00 ج.م</span>
        </div>
      </div>
      <div className="mt-1 border-t border-border pt-0.5 text-center text-[7px] text-muted-foreground">
        شكراً لتعاملكم — صدرت آلياً من نظرة · صفحة 1 من 1 · تكبير {scale}%
      </div>
    </div>
  );
}

function PhoneScreen() {
  return (
    <div className="mx-auto w-[64%] rounded-xl border-2 border-border bg-card p-1.5">
      <div className="flex items-center justify-between border-b border-border pb-1">
        <span className="text-[9px] font-semibold text-foreground">
          الفواتير
        </span>
        <span className="rounded bg-primary px-1 py-0.5 text-[7px] text-primary-foreground">
          جديدة
        </span>
      </div>
      <div className="mt-1 space-y-1">
        {invoiceList.map((invoice) => (
          <div
            key={invoice.id}
            className="rounded border border-border px-1 py-0.5"
          >
            <div className="flex items-center justify-between">
              <span className="text-[8px] font-medium tabular-nums text-foreground">
                {invoice.id}
              </span>
              <span className={statusClass(invoice.tone)}>
                {invoice.status}
              </span>
            </div>
            <div className="flex items-center justify-between">
              <span className="text-[7px] text-muted-foreground">
                شركة النيل للتجارة
              </span>
              <span className="text-[8px] tabular-nums text-foreground">
                {invoice.total}
              </span>
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

function Block({
  title,
  note,
  children,
}: {
  title: string;
  note?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="rounded-lg border border-border p-2">
      <div className="mb-1 flex items-center justify-between gap-1">
        <span className="text-[11px] font-medium text-foreground">{title}</span>
        {note ? (
          <span className="text-[9px] text-muted-foreground">{note}</span>
        ) : null}
      </div>
      {children}
    </div>
  );
}

function formatValue(key: keyof AppearanceDraft, value: unknown): string {
  if (key === "density")
    return densityLabel(value as AppearanceDraft["density"]);
  if (key === "mode")
    return value === "dark"
      ? "داكن"
      : value === "light"
        ? "فاتح"
        : "حسب النظام";
  if (typeof value === "boolean") return value ? "مفعّل" : "مقفول";
  if (typeof value === "number") return String(value);
  if (typeof value === "string") return value;
  return "مخصّص";
}

export function AppearancePreview({
  draft,
  palette,
  dirty,
  lastSavedAt,
  onApplySuggestion,
}: AppearancePreviewProps) {
  const rejected = mixHex(draft.primary, contrastWhite, 0.55);
  const rejectedRatio = contrastRatio(rejected, contrastWhite);
  const suggested = nearestAcceptable(rejected, contrastWhite);
  const suggestedRatio = contrastRatio(suggested, contrastWhite);
  const ratio = contrastRatio(draft.primary, palette.background);

  return (
    <div className="flex h-full flex-col gap-2">
      <div className="rounded-xl border border-border bg-card shadow-sm">
        <header className="flex flex-wrap items-center gap-1.5 border-b border-border px-2 py-1.5">
          <span className="text-xs font-semibold text-foreground">
            معاينة حية
          </span>
          <span className="rounded-full border border-border px-1.5 py-0.5 text-[10px] text-muted-foreground">
            مكوّنات حقيقية
          </span>
          <span className="ms-auto rounded-full bg-primary/10 px-1.5 py-0.5 text-[10px] font-medium text-primary">
            الثيم: {palette.name}
          </span>
        </header>
        <div className="grid gap-2 p-2">
          <Block title="1 · فاتورة فاتحة" note="نموذج + جدول">
            <InvoiceMini />
          </Block>
          <div className="dark rounded-lg bg-background p-1">
            <Block title="2 · نفس الفاتورة — وضع داكن">
              <InvoiceMini />
            </Block>
          </div>
          <Block title="3 · قائمة الفواتير" note="3 حالات">
            <div className="divide-y divide-border">
              {invoiceList.map((invoice) => (
                <div
                  key={invoice.id}
                  className="flex items-center justify-between py-1"
                >
                  <span className="text-[10px] font-medium tabular-nums text-foreground">
                    {invoice.id}
                  </span>
                  <span className="text-[10px] tabular-nums text-muted-foreground">
                    {invoice.total} ج.م
                  </span>
                  <span className={statusClass(invoice.tone)}>
                    {invoice.status}
                  </span>
                </div>
              ))}
            </div>
          </Block>
          <Block title="4 · طباعة A4" note={`${draft.printScale}%`}>
            <PrintSheet scale={draft.printScale} />
          </Block>
          <Block title="5 · شاشة الموبايل" note="3 حالات">
            <PhoneScreen />
          </Block>
          <Block title="6 · لون مرفوض" note="الحفظ بيتمنع">
            <div className="space-y-1">
              <div className="flex items-center gap-1.5 rounded border border-border px-1.5 py-1">
                <span
                  className="h-4 w-4 shrink-0 rounded"
                  style={{ backgroundColor: rejected }}
                />
                <span className="text-[10px] text-foreground">
                  <Hex value={rejected} /> كنص على أبيض ={" "}
                  <span className="tabular-nums">{rejectedRatio}:1</span>
                </span>
                <span className="ms-auto rounded-full bg-destructive/10 px-1.5 py-0.5 text-[9px] text-destructive-text">
                  مرفوض
                </span>
              </div>
              <div className="flex items-center gap-1.5 rounded border border-border px-1.5 py-1">
                <span
                  className="h-4 w-4 shrink-0 rounded"
                  style={{ backgroundColor: suggested }}
                />
                <span className="text-[10px] text-foreground">
                  أقرب درجة: <Hex value={suggested} /> ={" "}
                  <span className="tabular-nums">{suggestedRatio}:1</span>
                </span>
                <button
                  type="button"
                  onClick={() => onApplySuggestion(suggested)}
                  className="ms-auto rounded border border-border px-1.5 py-0.5 text-[9px] text-primary hover:bg-muted"
                >
                  تطبيق الاقتراح
                </button>
              </div>
            </div>
          </Block>
          <Block title="7 · الصلاحيات">
            <div className="space-y-1">
              <div className="flex items-center gap-1.5">
                <Check className="h-3 w-3 text-success-text" />
                <span className="text-[10px] text-foreground">
                  مالك الشركة والمدير — كل المقابض + الحفظ والرجوع لنسخة
                </span>
              </div>
              <div className="flex items-center gap-1.5">
                <span className="grid h-3 w-3 place-items-center rounded-full bg-muted text-[8px] text-muted-foreground">
                  —
                </span>
                <span className="text-[10px] text-muted-foreground">
                  الموظف — فاتح / داكن بس
                </span>
              </div>
            </div>
          </Block>
        </div>
      </div>

      <div className="flex flex-1 flex-col rounded-xl border border-border bg-card shadow-sm">
        <header className="flex items-center justify-between border-b border-border px-2 py-1.5">
          <span className="text-xs font-semibold text-foreground">
            حالة الإعدادات
          </span>
          <span className="text-[10px] text-muted-foreground">
            آخر حفظ: {lastSavedAt}
          </span>
        </header>
        <div className="flex-1 space-y-1 p-2">
          <div className="flex items-center justify-between rounded border border-border px-2 py-1">
            <span className="text-[10px] text-muted-foreground">
              تغييرات غير محفوظة
            </span>
            <span className="text-[11px] font-semibold tabular-nums text-foreground">
              {dirty.length}
            </span>
          </div>
          <div className="flex items-center justify-between rounded border border-border px-2 py-1">
            <span className="text-[10px] text-muted-foreground">
              فحص التباين (الأساسي على الخلفية)
            </span>
            <span className="text-[11px] font-semibold tabular-nums text-foreground">
              {ratio}:1
            </span>
          </div>
          <div className="flex items-center justify-between rounded border border-border px-2 py-1">
            <span className="text-[10px] text-muted-foreground">الكثافة</span>
            <span className="text-[11px] font-semibold text-foreground">
              {densityLabel(draft.density)}
            </span>
          </div>
          {dirty.length ? (
            <div className="rounded border border-border p-1.5">
              <span className="mb-1 block text-[10px] font-medium text-foreground">
                اللي اتغيّر ولسه متحفظش
              </span>
              <ul className="space-y-0.5">
                {dirty.map((key) => (
                  <li
                    key={key}
                    className="flex items-center gap-1 text-[10px] text-muted-foreground"
                  >
                    <span className="h-1 w-1 rounded-full bg-warning" />
                    {fieldLabels[key] ?? key}
                  </li>
                ))}
              </ul>
            </div>
          ) : (
            <p className="text-[10px] text-muted-foreground">
              مفيش تغييرات غير محفوظة — كل حاجة محفوظة.
            </p>
          )}
          <dl className="grid grid-cols-2 gap-x-2 gap-y-0.5 border-t border-border pt-1">
            {(Object.keys(fieldLabels) as (keyof AppearanceDraft)[]).map(
              (key) => (
                <div
                  key={key}
                  className="flex items-center justify-between gap-1 text-[10px]"
                >
                  <dt className="text-muted-foreground">{fieldLabels[key]}</dt>
                  <dd className="font-medium text-foreground">
                    {key === "primary" || key === "accent" ? (
                      <Hex value={draft[key]} />
                    ) : (
                      <span className="tabular-nums">
                        {formatValue(key, draft[key])}
                      </span>
                    )}
                  </dd>
                </div>
              ),
            )}
          </dl>
        </div>
        <div className="border-t border-border px-2 py-1.5 text-[10px] text-muted-foreground">
          الرجوع لآخر نسخة بيسترجع القيم المحفوظة قبل الحفظ.
        </div>
      </div>
    </div>
  );
}
