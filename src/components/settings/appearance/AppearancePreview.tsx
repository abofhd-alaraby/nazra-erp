import type { ThemePalette } from '@/lib/themeManager';
import { densityLabel, type AppearanceDraft } from './draft';

interface AppearancePreviewProps {
  draft: AppearanceDraft;
  palette: ThemePalette;
}

const rows = [
  { name: 'رخام كرارة 60×60', qty: 24, price: '175.00', total: '4,200.00' },
  { name: 'تركيب وتربيع', qty: 1, price: '0.00', total: '0.00' },
];

function InvoiceMini() {
  return (
    <div className="rounded-lg border border-border bg-card p-2.5">
      <div className="flex items-center justify-between">
        <span className="text-sm font-semibold text-foreground">فاتورة جديدة</span>
        <span className="rounded-full bg-warning/15 px-2 py-0.5 text-[10px] font-medium text-warning-text">
          مسودة
        </span>
      </div>
      <div className="mt-2 grid grid-cols-3 gap-1.5">
        {[
          { label: 'العميل', value: 'شركة النيل للتجارة' },
          { label: 'التاريخ', value: '17/12/2026' },
          { label: 'الرقم', value: 'INV-1042' },
        ].map((field) => (
          <div key={field.label} className="rounded-md border border-border px-1.5 py-1">
            <span className="block text-[10px] text-muted-foreground">{field.label}</span>
            <span className="block truncate text-[11px] font-medium text-foreground">{field.value}</span>
          </div>
        ))}
      </div>
      <table className="mt-2 w-full text-[11px]">
        <thead>
          <tr className="text-muted-foreground">
            <th className="py-1 text-start font-medium">الصنف</th>
            <th className="py-1 text-end font-medium">الكمية</th>
            <th className="py-1 text-end font-medium">السعر</th>
            <th className="py-1 text-end font-medium">الإجمالي</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row.name} className="border-t border-border text-foreground">
              <td className="py-1 text-start">{row.name}</td>
              <td className="py-1 text-end tabular-nums">{row.qty}</td>
              <td className="py-1 text-end tabular-nums">{row.price}</td>
              <td className="py-1 text-end tabular-nums">{row.total}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="mt-2 flex items-center justify-between border-t border-border pt-1.5">
        <span className="text-[11px] text-muted-foreground">الإجمالي</span>
        <span className="text-sm font-bold tabular-nums text-foreground">4,788.00 ج.م</span>
      </div>
      <div className="mt-2 flex gap-1.5">
        <span className="rounded-md bg-primary px-2.5 py-1 text-[11px] font-medium text-primary-foreground">
          حفظ
        </span>
        <span className="rounded-md border border-border px-2.5 py-1 text-[11px] text-muted-foreground">
          إلغاء
        </span>
      </div>
    </div>
  );
}

export function AppearancePreview({ draft, palette }: AppearancePreviewProps) {
  return (
    <div className="flex flex-col gap-3">
      <div className="rounded-xl border border-border bg-card shadow-sm">
        <header className="flex flex-wrap items-center gap-2 border-b border-border px-3 py-2">
          <span className="grid h-5 w-5 place-items-center rounded-full bg-success/15 text-[10px] text-success-text">
            ●
          </span>
          <h3 className="text-sm font-semibold text-foreground">معاينة حية</h3>
          <span className="rounded-full border border-border px-2 py-0.5 text-[11px] text-muted-foreground">
            مكوّنات حقيقية
          </span>
          <span className="ms-auto rounded-full bg-primary/10 px-2 py-0.5 text-[11px] font-medium text-primary">
            الثيم: {palette.name}
          </span>
        </header>
        <div className="space-y-3 p-3">
          <div>
            <span className="mb-1 block text-[11px] text-muted-foreground">فاتورة جديدة — نموذج + جدول</span>
            <InvoiceMini />
          </div>
          <div className="dark rounded-lg bg-background p-2">
            <span className="mb-1 block text-[11px] text-muted-foreground">نفس الفاتورة — وضع داكن</span>
            <InvoiceMini />
          </div>
        </div>
      </div>

      <div className="rounded-xl border border-border bg-card p-3 shadow-sm">
        <div className="flex items-center justify-between">
          <span className="text-sm font-semibold text-foreground">الإعدادات المطبقة</span>
          <span className="text-[11px] text-muted-foreground">{draft.paletteId}</span>
        </div>
        <dl className="mt-2 space-y-1 text-[11px]">
          {[
            { label: 'الوضع', value: draft.mode === 'system' ? 'حسب النظام' : draft.mode === 'dark' ? 'داكن' : 'فاتح' },
            { label: 'الخط', value: `${draft.fontFamily} · ${draft.baseSize}px · ${draft.lineHeight.toFixed(2)}` },
            { label: 'الأساسي', value: draft.primary },
            { label: 'الاستدارة', value: `${draft.radius}px` },
            { label: 'الكثافة', value: densityLabel(draft.density) },
            { label: 'تكبير الطباعة', value: `${draft.printScale}%` },
          ].map((item) => (
            <div key={item.label} className="flex items-center justify-between gap-2 border-b border-border/60 pb-1">
              <dt className="text-muted-foreground">{item.label}</dt>
              <dd className="font-medium tabular-nums text-foreground">{item.value}</dd>
            </div>
          ))}
        </dl>
        <p className="mt-2 text-[11px] text-muted-foreground">
          الرجوع لنسخة قديمة بيحفظ الحالية الأول — مفيش تعديل بيضيع.
        </p>
      </div>
    </div>
  );
}
