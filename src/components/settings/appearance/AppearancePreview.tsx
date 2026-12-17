import { Check } from '@/ui/icons';
import { contrastWhite, type ThemePalette } from '@/lib/themeManager';
import { contrastRatio, mixHex, nearestAcceptable } from './contrast';
import { densityLabel, type AppearanceDraft } from './draft';

interface AppearancePreviewProps {
  draft: AppearanceDraft;
  palette: ThemePalette;
  onApplySuggestion: (hex: string) => void;
}

const rows = [
  { name: 'رخام كرارة 60×60', qty: 24, price: '175.00', total: '4,200.00' },
  { name: 'تركيب وتربيع', qty: 1, price: '0.00', total: '0.00' },
];

const invoiceList = [
  { id: 'INV-1042', total: '4,788.00', status: 'مدفوعة', tone: 'success' },
  { id: 'INV-1041', total: '12,300.00', status: 'معلّقة', tone: 'warning' },
  { id: 'INV-1040', total: '960.00', status: 'متأخرة', tone: 'destructive' },
];

const changeLogFor = (primary: string) => [
  { who: 'محمد العربي', what: `اللون الأساسي: من الأزرق القديم إلى ${primary}`, when: 'اليوم 5:40 م' },
  { who: 'محمد العربي', what: 'الاستدارة: من 8px إلى 12px', when: 'اليوم 5:38 م' },
  { who: 'محمد العربي', what: 'كثافة الجداول: مضغوط ← متوسط', when: 'اليوم 5:31 م' },
  { who: 'سارة فؤاد', what: 'الخط: من Tajawal إلى Cairo', when: 'أمس 4:12 م' },
  { who: 'محمد العربي', what: 'حفظ نسخة #4 (النسخة الحالية)', when: 'أمس 11:20 ص' },
  { who: 'محمد العربي', what: 'مقاس «عنوان صفحة»: من 20px إلى 22px', when: 'أمس 10:05 ص' },
  { who: 'النظام', what: 'إرجاع لنسخة #3 بعد تجربة كثافة مضغوطة', when: 'أمس 9:40 ص' },
];

function InvoiceMini() {
  return (
    <div className="rounded-lg border border-border bg-card p-2">
      <div className="flex items-center justify-between">
        <span className="text-xs font-semibold text-foreground">فاتورة جديدة</span>
        <span className="rounded-full bg-warning/15 px-1.5 py-0.5 text-[9px] font-medium text-warning-text">مسودة</span>
      </div>
      <div className="mt-1.5 grid grid-cols-3 gap-1">
        {[
          { label: 'العميل', value: 'شركة النيل للتجارة' },
          { label: 'التاريخ', value: '17/12/2026' },
          { label: 'الرقم', value: 'INV-1042' },
        ].map((field) => (
          <div key={field.label} className="rounded border border-border px-1 py-0.5">
            <span className="block text-[9px] text-muted-foreground">{field.label}</span>
            <span className="block truncate text-[10px] font-medium text-foreground">{field.value}</span>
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
            <tr key={row.name} className="border-t border-border text-foreground">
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
        <span className="text-xs font-bold tabular-nums text-foreground">4,788.00 ج.م</span>
      </div>
      <div className="mt-1.5 flex gap-1">
        <span className="rounded bg-primary px-2 py-0.5 text-[10px] font-medium text-primary-foreground">حفظ</span>
        <span className="rounded border border-border px-2 py-0.5 text-[10px] text-muted-foreground">إلغاء</span>
      </div>
    </div>
  );
}

function Block({ title, note, children }: { title: string; note?: string; children: React.ReactNode }) {
  return (
    <div className="rounded-lg border border-border p-2">
      <div className="mb-1 flex items-center justify-between gap-1">
        <span className="text-[11px] font-medium text-foreground">{title}</span>
        {note ? <span className="text-[9px] text-muted-foreground">{note}</span> : null}
      </div>
      {children}
    </div>
  );
}

export function AppearancePreview({ draft, palette, onApplySuggestion }: AppearancePreviewProps) {
  const changeLog = changeLogFor(draft.primary);
  const rejected = mixHex(draft.primary, contrastWhite, 0.55);
  const rejectedRatio = contrastRatio(rejected, contrastWhite);
  const suggested = nearestAcceptable(rejected, contrastWhite);
  const suggestedRatio = contrastRatio(suggested, contrastWhite);

  return (
    <div className="flex h-full flex-col gap-2">
      <div className="rounded-xl border border-border bg-card shadow-sm">
        <header className="flex flex-wrap items-center gap-1.5 border-b border-border px-2 py-1.5">
          <span className="text-xs font-semibold text-foreground">معاينة حية</span>
          <span className="rounded-full border border-border px-1.5 py-0.5 text-[10px] text-muted-foreground">مكوّنات حقيقية</span>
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
                <div key={invoice.id} className="flex items-center justify-between py-1">
                  <span className="text-[10px] font-medium tabular-nums text-foreground">{invoice.id}</span>
                  <span className="text-[10px] tabular-nums text-muted-foreground">{invoice.total} ج.م</span>
                  <span
                    className={
                      invoice.tone === 'success'
                        ? 'rounded-full bg-success/15 px-1.5 py-0.5 text-[9px] text-success-text'
                        : invoice.tone === 'warning'
                          ? 'rounded-full bg-warning/15 px-1.5 py-0.5 text-[9px] text-warning-text'
                          : 'rounded-full bg-destructive/10 px-1.5 py-0.5 text-[9px] text-destructive-text'
                    }
                  >
                    {invoice.status}
                  </span>
                </div>
              ))}
            </div>
          </Block>
          <Block title="4 · طباعة A4" note={`${draft.printScale}%`}>
            <div className="mx-auto w-[70%] rounded border border-border bg-card p-2 shadow-sm">
              <div className="flex items-center justify-between border-b border-border pb-1">
                <span className="text-[9px] font-semibold text-foreground">شركة النيل للتجارة</span>
                <span className="text-[8px] text-muted-foreground">INV-1042</span>
              </div>
              <div className="mt-1 space-y-0.5">
                {[0, 1, 2].map((line) => (
                  <span key={line} className="block h-1 rounded-full bg-muted" />
                ))}
              </div>
            </div>
          </Block>
          <Block title="5 · شاشة الموبايل">
            <div className="mx-auto w-[46%] rounded-xl border-2 border-border bg-card p-1.5">
              <div className="flex items-center justify-between">
                <span className="h-1.5 w-6 rounded-full bg-primary" />
                <span className="h-1.5 w-1.5 rounded-full bg-muted-foreground" />
              </div>
              <div className="mt-1.5 space-y-1">
                {[0, 1].map((line) => (
                  <div key={line} className="rounded border border-border p-1">
                    <span className="block h-1 w-8 rounded-full bg-muted" />
                    <span className="mt-0.5 block h-1 w-12 rounded-full bg-primary/40" />
                  </div>
                ))}
              </div>
            </div>
          </Block>
          <Block title="6 · لون مرفوض" note="الحفظ بيتمنع">
            <div className="space-y-1">
              <div className="flex items-center gap-1.5 rounded border border-border px-1.5 py-1">
                <span className="h-4 w-4 rounded" style={{ backgroundColor: rejected }} />
                <span className="text-[10px] text-foreground">{rejected} كنص على أبيض = {rejectedRatio}:1</span>
                <span className="ms-auto rounded-full bg-destructive/10 px-1.5 py-0.5 text-[9px] text-destructive-text">مرفوض</span>
              </div>
              <div className="flex items-center gap-1.5 rounded border border-border px-1.5 py-1">
                <span className="h-4 w-4 rounded" style={{ backgroundColor: suggested }} />
                <span className="text-[10px] text-foreground">أقرب درجة: {suggested} = {suggestedRatio}:1</span>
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
                <span className="text-[10px] text-foreground">مالك الشركة والمدير — كل المقابض + الحفظ والرجوع لنسخة</span>
              </div>
              <div className="flex items-center gap-1.5">
                <span className="grid h-3 w-3 place-items-center rounded-full bg-muted text-[8px] text-muted-foreground">—</span>
                <span className="text-[10px] text-muted-foreground">الموظف — فاتح / داكن بس</span>
              </div>
            </div>
          </Block>
        </div>
      </div>

      <div className="flex flex-1 flex-col rounded-xl border border-border bg-card shadow-sm">
        <header className="flex items-center justify-between border-b border-border px-2 py-1.5">
          <span className="text-xs font-semibold text-foreground">آخر التغييرات</span>
          <span className="text-[10px] text-muted-foreground">سجل النسخ</span>
        </header>
        <div className="divide-y divide-border">
          {changeLog.map((entry) => (
            <div key={entry.what} className="flex items-start gap-1.5 px-2 py-1">
              <span className="mt-1 h-1.5 w-1.5 shrink-0 rounded-full bg-primary" />
              <span className="text-[10px] leading-tight text-foreground">
                {entry.who} — {entry.what}
              </span>
              <span className="ms-auto shrink-0 text-[9px] text-muted-foreground">{entry.when}</span>
            </div>
          ))}
        </div>
        <div className="px-2 py-1.5 text-[10px] text-muted-foreground">
          الرجوع لنسخة قديمة بيحفظ الحالية الأول — مفيش تعديل بيضيع. الكثافة الحالية: {densityLabel(draft.density)}.
        </div>
      </div>
    </div>
  );
}
