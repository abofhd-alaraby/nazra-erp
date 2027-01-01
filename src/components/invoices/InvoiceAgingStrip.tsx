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
import { Clock3 } from "@/ui/icons";
import { Amount } from "@/components/shared/amount/Amount";
import { invoiceCountLabel } from "@/lib/invoices/labels";
import { cn } from "@/lib/utils";
import { oldestOverdueBucket, orderForDisplay } from "@/lib/invoices/aging";
import type { AgingBucketKey, AgingBucketResult } from "@/lib/invoices/aging";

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
  /** Used when the chip carries no numeric range. */
  label?: string;
  /**
   * The numeric range, rendered in its own LTR island. In an RTL line a bare
   * "0–30" is read as "30–0", so the range is isolated and the unit follows it.
   */
  range?: string;
  /** Spoken in full by the chip's accessible name. */
  description: string;
  className: string;
}

/**
 * Tone per bucket, tokens only. The three overdue ranges climb the same
 * warning tint so "later" always reads as "worse", and the tone stops at /30
 * where --warning-text still measures above the 4.5:1 body-text floor.
 */
/** An empty bucket is not a warning, so it drops the tint. */
const EMPTY_TONE_CLASS = "border-border bg-muted/60 text-muted-foreground";

const BUCKET_SPEC: Record<AgingBucketKey, BucketSpec> = {
  not_due: {
    label: "غير مستحقة",
    description: "لم يحن تاريخ استحقاقها",
    className: "border-border bg-muted text-foreground",
  },
  d0_30: {
    range: "0–30",
    description: "متأخرة من يوم إلى 30 يومًا",
    className: "border-warning/30 bg-warning/10 text-warning-text",
  },
  d31_60: {
    range: "31–60",
    description: "متأخرة من 31 إلى 60 يومًا",
    className: "border-violet/40 bg-violet/10 text-violet-text",
  },
  d61_90: {
    range: "61–90",
    description: "متأخرة من 61 إلى 90 يومًا",
    className: "border-destructive/30 bg-destructive/5 text-destructive-text",
  },
  d90_plus: {
    range: "+90",
    description: "متأخرة أكثر من 90 يومًا",
    className:
      "border-destructive/40 bg-destructive/10 text-destructive-text font-semibold",
  },
  no_due_date: {
    label: "بدون تاريخ استحقاق",
    description: "لا يوجد تاريخ استحقاق مسجّل",
    className:
      "border-dashed border-border bg-background text-muted-foreground",
  },
};

export function InvoiceAgingStrip({
  buckets,
  canSeeMoney,
  dense = false,
}: InvoiceAgingStripProps) {
  const hasDebt = buckets.some((bucket) => bucket.count > 0);
  // The two "not overdue" buckets are shown last only when they carry rows:
  // an empty "no due date" chip would look like a gap in the data.
  const visible = buckets.filter(
    (bucket) =>
      bucket.count > 0 ||
      bucket.key === "d0_30" ||
      bucket.key === "d31_60" ||
      bucket.key === "d61_90" ||
      bucket.key === "d90_plus",
  );
  // The oldest bucket that carries debt leads the strip: the partner asked for
  // the number that needs chasing to be readable at first glance, not after a
  // scroll. The rest keep the range order, so nothing else moves.
  const oldest = oldestOverdueBucket(buckets);
  const ordered = orderForDisplay(visible);

  return (
    <section
      aria-label="أعمار الدين"
      className={
        dense
          ? // Narrow screens let the strip take a second line instead of clipping a
            // range or hiding it behind a sideways scroll. Desktop keeps the single
            // line the owner approved.
            "flex min-w-0 flex-wrap items-center gap-1 md:flex-nowrap"
          : "rounded-md border border-border/70 bg-card px-3 py-2"
      }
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
        <ul
          className={
            dense
              ? // Phones wrap the strip onto a second line instead of hiding ranges
                // behind a sideways scroll: a clipped range reads as missing data, and
                // a scroll nobody can see is not an affordance. From md up it stays the
                // single line the owner approved.
                "flex min-w-0 flex-wrap items-center gap-0.5 md:shrink-0 md:flex-nowrap md:overflow-visible"
              : "flex flex-wrap items-center gap-1.5"
          }
        >
          {ordered.map((bucket) => {
            const spec = BUCKET_SPEC[bucket.key];
            const toneClass =
              bucket.count === 0 ? EMPTY_TONE_CLASS : spec.className;
            const isOldest = bucket.key === oldest;
            return (
              <li
                key={bucket.key}
                className={cn(
                  dense
                    ? "inline-flex items-center gap-1 whitespace-nowrap rounded border px-1 py-0.5 text-2xs"
                    : "inline-flex items-center gap-1.5 whitespace-nowrap rounded-md border px-2 py-1 text-xs",
                  toneClass,
                  // The lead chip also carries weight and a ring: the oldest debt
                  // must survive a glance, not just a careful read.
                  isOldest &&
                    "font-bold ring-1 ring-inset ring-current/40 shadow-sm",
                )}
                data-oldest={isOldest ? "true" : undefined}
                title={`${isOldest ? "أقدم شريحة متأخرة · " : ""}${spec.description} · ${invoiceCountLabel(bucket.count)}`}
                aria-label={`${isOldest ? "أقدم شريحة متأخرة · " : ""}${spec.description} · ${invoiceCountLabel(bucket.count)}`}
              >
                {isOldest && (
                  // The lead is said in words, not only in weight and ring: a
                  // partner reading a screenshot without the amounts has to be
                  // able to tell which chip claimed the lead, and a strip with
                  // nothing overdue carries no tag at all.
                  <span
                    aria-hidden
                    className="rounded-sm border border-current/40 px-1 text-3xs font-semibold leading-4"
                  >
                    الأقدم
                  </span>
                )}
                {dense ? (
                  // One line has no room for «يوم» or the counted noun: the chip
                  // keeps the range and the money, and the count rides in the
                  // tooltip and the accessible name.
                  <>
                    <span dir="ltr" className="inline-block tabular-nums">
                      {spec.range ?? spec.label}
                    </span>
                    {canSeeMoney && bucket.count > 0 && (
                      <>
                        <span className="opacity-60" aria-hidden>
                          ·
                        </span>
                        <Amount
                          value={bucket.remaining}
                          withSymbol={false}
                          trimZeros
                          className="font-bold"
                        />
                      </>
                    )}
                  </>
                ) : (
                  <>
                    <span>
                      {spec.range ? (
                        <>
                          <span dir="ltr" className="inline-block tabular-nums">
                            {spec.range}
                          </span>{" "}
                          يوم
                        </>
                      ) : (
                        spec.label
                      )}
                    </span>
                    <span className="font-bold">
                      {invoiceCountLabel(bucket.count)}
                    </span>
                    {canSeeMoney && bucket.count > 0 && (
                      <>
                        <span className="opacity-60" aria-hidden>
                          ·
                        </span>
                        <Amount
                          value={bucket.remaining}
                          withSymbol={false}
                          trimZeros
                          className="font-medium"
                        />
                      </>
                    )}
                  </>
                )}
              </li>
            );
          })}
        </ul>
      ) : (
        <p className="text-xs text-muted-foreground">
          مفيش أرصدة متبقية على أي فاتورة.
        </p>
      )}
      {hasDebt && dense && (
        // «غير مدفوعة» counts one status; the strip counts every invoice that
        // still owes money, partial ones included. Say it where the numbers are.
        <span
          // The hint is the first thing to go when the band runs out of width:
          // the same sentence is the chip tooltip, and at 1280 the band needs
          // the space for the «مستحق التحصيل» amount.
          className="hidden whitespace-nowrap text-2xs text-muted-foreground 2xl:inline"
          title="أعمار الدين تعدّ كل فاتورة عليها رصيد متبقٍ، ومنها المدفوعة جزئيًا. شارة «غير مدفوعة» تعدّ الفواتير غير المدفوعة فقط."
        >
          تشمل المدفوعة جزئيًا
        </span>
      )}
    </section>
  );
}
