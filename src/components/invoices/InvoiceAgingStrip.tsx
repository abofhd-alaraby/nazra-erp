/**
 * Debt-aging strip for the invoices screen (suggestion 7).
 *
 * Reads the buckets computed by `@/lib/invoices/aging` — it never queries and
 * never decides a bucket itself. Presentation only: counts, remaining balance
 * per bucket, and the warning tone on everything already past its due date.
 *
 * Colour is never the only signal: every chip carries its range as text, and
 * the oldest bucket is also heavier in weight.
 */
import { Clock3 } from 'lucide-react';
import { Amount } from '@/components/shared/amount/Amount';
import { formatNumber } from '@/lib/format';
import { cn } from '@/lib/utils';
import type { AgingBucketKey, AgingBucketResult } from '@/lib/invoices/aging';

interface InvoiceAgingStripProps {
  buckets: readonly AgingBucketResult[];
  /** Amounts are hidden for roles without the invoice money field. */
  canSeeMoney: boolean;
  /**
   * One line, no heading and no hint: the strip sits inside the summary band
   * on the invoices screen, where a second heading would cost a table row.
   */
  dense?: boolean;
}

interface BucketSpec {
  label: string;
  /** Spoken in full by the chip's accessible name. */
  description: string;
  className: string;
}

/**
 * Tone per bucket, tokens only. The three overdue ranges climb the same
 * warning tint so "later" always reads as "worse", and the tone stops at /30
 * where --warning-text still measures above the 4.5:1 body-text floor.
 */
const BUCKET_SPEC: Record<AgingBucketKey, BucketSpec> = {
  not_due: {
    label: 'غير مستحقة',
    description: 'لم يحن تاريخ استحقاقها',
    className: 'border-border bg-muted text-foreground',
  },
  d0_30: {
    label: '0–30 يوم',
    description: 'متأخرة من يوم إلى 30 يومًا',
    className: 'border-warning/30 bg-warning/10 text-warning-text',
  },
  d31_60: {
    label: '31–60 يوم',
    description: 'متأخرة من 31 إلى 60 يومًا',
    className: 'border-violet/40 bg-violet/10 text-violet-text',
  },
  d61_plus: {
    label: '61+ يوم',
    description: 'متأخرة أكثر من 60 يومًا',
    className: 'border-destructive/40 bg-destructive/10 text-destructive-text font-semibold',
  },
  no_due_date: {
    label: 'بدون تاريخ استحقاق',
    description: 'لا يوجد تاريخ استحقاق مسجّل',
    className: 'border-dashed border-border bg-background text-muted-foreground',
  },
};

export function InvoiceAgingStrip({ buckets, canSeeMoney, dense = false }: InvoiceAgingStripProps) {
  const hasDebt = buckets.some((bucket) => bucket.count > 0);
  // The two "not overdue" buckets are shown last only when they carry rows:
  // an empty "no due date" chip would look like a gap in the data.
  const visible = buckets.filter(
    (bucket) => bucket.count > 0 || bucket.key === 'd0_30' || bucket.key === 'd31_60' || bucket.key === 'd61_plus',
  );

  return (
    <section
      aria-label="أعمار الدين"
      className={dense
        ? 'flex shrink-0 flex-nowrap items-center gap-1'
        : 'rounded-md border border-border/70 bg-card px-3 py-2'}
    >
      {dense ? (
        <span
          className="flex shrink-0 items-center gap-1 whitespace-nowrap text-xs font-medium text-muted-foreground"
          title="أعمار الدين — محسوبة من تاريخ الاستحقاق، الأرصدة المتبقية فقط"
        >
          <Clock3 className="h-3.5 w-3.5" aria-hidden />
          <span className="sr-only">أعمار الدين</span>
        </span>
      ) : (
      <div className="mb-1.5 flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-1.5 text-sm font-medium">
          <Clock3 className="h-3.5 w-3.5 text-muted-foreground" aria-hidden />
          أعمار الدين
        </div>
        <p className="text-xs text-muted-foreground">
          محسوبة من تاريخ الاستحقاق · الأرصدة المتبقية فقط
        </p>
      </div>
      )}
      {hasDebt ? (
        <ul className={dense ? 'flex flex-nowrap items-center gap-1' : 'flex flex-wrap items-center gap-1.5'}>
          {visible.map((bucket) => {
            const spec = BUCKET_SPEC[bucket.key];
            return (
              <li
                key={bucket.key}
                className={cn(
                  dense
                    ? 'inline-flex items-center gap-1 whitespace-nowrap rounded border px-1.5 py-0.5 text-xs'
                    : 'inline-flex items-center gap-1.5 whitespace-nowrap rounded-md border px-2 py-1 text-xs',
                  spec.className,
                )}
                title={`${spec.description} · ${formatNumber(bucket.count)} فاتورة`}
              >
                <span>{spec.label}</span>
                <span className="font-bold tabular-nums" aria-label={`${formatNumber(bucket.count)} فاتورة`}>
                  {formatNumber(bucket.count)}
                </span>
                {canSeeMoney && bucket.count > 0 && (
                  // The counts always show; the money rides along only while the
                  // band is wide enough to hold it beside the summary chips.
                  <span className="hidden items-center gap-1 @min-[1250px]:inline-flex">
                    <span className="opacity-60" aria-hidden>·</span>
                    <Amount value={bucket.remaining} withSymbol={false} trimZeros className="font-medium" />
                  </span>
                )}
              </li>
            );
          })}
        </ul>
      ) : (
        <p className="text-xs text-muted-foreground">مفيش أرصدة متبقية على أي فاتورة.</p>
      )}
    </section>
  );
}
