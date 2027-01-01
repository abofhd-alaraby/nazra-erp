import { useState } from "react";
import { toast } from "sonner";
import { Card } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useNavigate } from "@/lib/router-compat";
import {
  BookOpen,
  AlertCircle,
  CheckCircle2,
  Copy,
  Check,
  MinusCircle,
  Wand2,
} from "@/ui/icons";
import { usePostingLog, useEnsureLogisticsAccounts } from "@/hooks/accounting";
import {
  formatDateTime,
  formatDateTimeWithSeconds,
  formatNumber,
} from "@/lib/format";

interface LogRow {
  id: string;
  document_type: string;
  document_id: string;
  document_number: string | null;
  journal_id: string | null;
  status: "success" | "skipped" | "failed";
  reason: string | null;
  total_amount: number | null;
  created_at: string;
}

const TYPE_LABEL: Record<string, string> = {
  goods_receipt: "إيصال استلام",
  purchase_invoice: "فاتورة مشتريات",
  delivery_note: "إذن تسليم",
};
const TYPE_ROUTE: Record<string, string> = {
  goods_receipt: "/goods-receipts",
  purchase_invoice: "/purchase-invoices",
  delivery_note: "/delivery-notes",
};

function StatusBadge({ s }: { s: LogRow["status"] }) {
  if (s === "success")
    return (
      <Badge className="bg-success/10 text-success border-success/30">
        <CheckCircle2 className="h-3 w-3 ms-1" /> نجح
      </Badge>
    );
  if (s === "skipped")
    return (
      <Badge variant="outline">
        <MinusCircle className="h-3 w-3 ms-1" /> متخطّى
      </Badge>
    );
  return (
    <Badge variant="destructive">
      <AlertCircle className="h-3 w-3 ms-1" /> فشل
    </Badge>
  );
}

export default function PostingLogPage() {
  const navigate = useNavigate();
  const { data: rows = [], isLoading } = usePostingLog();
  const ensureAccounts = useEnsureLogisticsAccounts();
  const failure = ensureAccounts.failure;
  const [refCopied, setRefCopied] = useState(false);

  // The toast is transient, and the reference is the only handle support has on
  // the restricted failure log. Copying it from a field the user can also select
  // by hand is what makes it recoverable.
  const copyRef = async () => {
    if (!failure?.ref) return;
    try {
      await navigator.clipboard.writeText(failure.ref);
      setRefCopied(true);
      window.setTimeout(() => setRefCopied(false), 2000);
    } catch {
      toast.error("تعذّر النسخ — حدّد الرقم في الخانة وانسخه يدويًا.");
    }
  };

  const failed = rows.filter((r) => r.status === "failed").length;
  const success = rows.filter((r) => r.status === "success").length;
  const skipped = rows.filter((r) => r.status === "skipped").length;

  return (
    <div className="container mx-auto p-4 space-y-4">
      <div className="flex items-start justify-between gap-3 flex-wrap">
        <div className="flex items-center gap-2">
          <BookOpen className="h-6 w-6 text-primary" />
          <div>
            <h1 className="text-2xl font-bold">سجل الترحيل المحاسبي</h1>
            <p className="text-sm text-muted-foreground">
              تتبّع تلقائي للقيود اليومية المتولّدة من إيصالات الاستلام، إذونات
              التسليم، وفواتير المشتريات.
            </p>
          </div>
        </div>
        <Button
          variant="outline"
          onClick={() => ensureAccounts.mutate()}
          disabled={ensureAccounts.isPending}
        >
          <Wand2 className="h-4 w-4 ms-1" />
          {ensureAccounts.isPending ? "جارٍ الإعداد…" : "إعداد حسابات الترحيل"}
        </Button>
      </div>

      {failure && (
        <Card
          role="alert"
          className="p-4 border-destructive/40 bg-destructive/5 space-y-3"
        >
          <div className="flex items-start gap-2">
            <AlertCircle className="h-4 w-4 text-destructive mt-0.5 shrink-0" />
            <div className="text-sm space-y-1">
              <div className="font-semibold">تعذّر إعداد حسابات الترحيل</div>
              <div className="text-muted-foreground">{failure.message}</div>
              {failure.rolledBack && (
                <div className="text-muted-foreground">
                  العملية اتلغت بالكامل — مفيش أي حساب أو ربط اتثبت.
                </div>
              )}
            </div>
          </div>

          {failure.ref && (
            <div className="space-y-1">
              <label
                htmlFor="posting-map-ref"
                className="text-xs font-medium"
              >
                الرقم المرجعي — ابعتُه للدعم مع وقت المحاولة
              </label>
              <div className="flex items-center gap-2">
                <Input
                  id="posting-map-ref"
                  readOnly
                  dir="ltr"
                  value={failure.ref}
                  onFocus={(e) => e.currentTarget.select()}
                  className="font-mono text-xs"
                />
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  onClick={copyRef}
                >
                  {refCopied ? (
                    <Check className="h-4 w-4 ms-1" />
                  ) : (
                    <Copy className="h-4 w-4 ms-1" />
                  )}
                  {refCopied ? "اتنسخ" : "نسخ"}
                </Button>
              </div>
            </div>
          )}

          <Button
            type="button"
            size="sm"
            variant="ghost"
            onClick={ensureAccounts.clearFailure}
          >
            إغلاق
          </Button>
        </Card>
      )}

      <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">الإجمالي</div>
          <div className="text-2xl font-bold">{rows.length}</div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">قيود ناجحة</div>
          <div className="text-2xl font-bold text-success">{success}</div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">متخطّاة</div>
          <div className="text-2xl font-bold">{skipped}</div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">فشل</div>
          <div className="text-2xl font-bold text-destructive">{failed}</div>
        </Card>
      </div>

      {failed > 0 && (
        <Card className="p-4 bg-destructive/5 border-destructive/30 text-sm">
          ⚠ يوجد {failed} عملية ترحيل فاشلة. الأسباب الشائعة:{" "}
          <strong>غياب ربط حساب</strong> (INVENTORY, AP, COGS, GR_IR_CLEARING)
          أو <strong>فترة مالية مغلقة</strong>. راجع{" "}
          <button
            className="underline text-primary"
            onClick={() => navigate("/accounting/chart-of-accounts")}
          >
            دليل الحسابات
          </button>
          .
        </Card>
      )}

      <Card className="p-4">
        {isLoading ? (
          <div className="text-center py-8 text-muted-foreground">
            جارٍ التحميل…
          </div>
        ) : rows.length === 0 ? (
          <div className="text-center py-12 text-muted-foreground">
            لا توجد قيود محاسبية مولّدة بعد. ستظهر هنا تلقائياً عند ترحيل أول
            وثيقة.
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="text-muted-foreground border-b">
                <tr className="text-start">
                  <th className="p-2">التاريخ</th>
                  <th className="p-2">النوع</th>
                  <th className="p-2">الرقم</th>
                  <th className="p-2">المبلغ</th>
                  <th className="p-2">الحالة</th>
                  <th className="p-2">السبب / ملاحظة</th>
                  <th className="p-2">القيد</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id} className="border-b hover:bg-muted/30">
                    <td className="p-2 text-xs">
                      {formatDateTimeWithSeconds(new Date(r.created_at))}
                    </td>
                    <td className="p-2">
                      {TYPE_LABEL[r.document_type] ?? r.document_type}
                    </td>
                    <td className="p-2">
                      <button
                        className="font-mono text-primary hover:underline"
                        onClick={() =>
                          navigate(
                            `${TYPE_ROUTE[r.document_type]}/${r.document_id}`,
                          )
                        }
                      >
                        {r.document_number ?? r.document_id.slice(0, 8)}
                      </button>
                    </td>
                    <td className="p-2 font-semibold">
                      {r.total_amount != null
                        ? formatNumber(Number(r.total_amount))
                        : "—"}
                    </td>
                    <td className="p-2">
                      <StatusBadge s={r.status} />
                    </td>
                    <td className="p-2 text-xs text-muted-foreground max-w-[280px] truncate">
                      {r.reason ?? "—"}
                    </td>
                    <td className="p-2">
                      {r.journal_id ? (
                        <button
                          className="text-primary hover:underline text-xs"
                          onClick={() =>
                            navigate(
                              `/accounting/journals?journal=${r.journal_id}`,
                            )
                          }
                        >
                          عرض القيد
                        </button>
                      ) : (
                        "—"
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </div>
  );
}
