import { useParams, useNavigate, Link } from "@/lib/router-compat";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Separator } from "@/components/ui/separator";
import {
  ArrowRight,
  CheckCircle,
  XCircle,
  FileText,
  Loader2,
  AlertTriangle,
} from "@/ui/icons";
import { useToast } from "@/hooks/use-toast";
import { useAuth } from "@/hooks/useAuth";
import { CREDIT_NOTE_STATUS_LABELS } from "./types";
import {
  useCreditNoteDetail,
  useCreditNoteItems,
  useCreditNoteJournal,
  useConfirmCreditNote,
  useCancelCreditNote,
} from "@/hooks/useCreditNotes";
import { formatDate, formatNumber, formatMoney } from "@/lib/format";

export default function CreditNoteDetailsPage() {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const { toast } = useToast();
  const { userRole } = useAuth();

  const canManage = userRole === "admin" || userRole === "accountant";

  const { data: cn, isLoading } = useCreditNoteDetail(id);
  const { data: items = [] } = useCreditNoteItems(id);
  const { data: journal } = useCreditNoteJournal(id);

  const confirmMut = useConfirmCreditNote(id);
  const cancelMut = useCancelCreditNote(id);

  const handleConfirm = () =>
    confirmMut.mutate(id!, {
      onSuccess: (res: unknown) => {
        const r = (res ?? {}) as {
          journal?: { success?: boolean };
          stock?: { success?: boolean };
        };
        toast({
          title: "تم تأكيد المرتجع",
          description: `قيد محاسبي: ${r.journal?.success ? "تم ✓" : "فشل"} • مخزون: ${r.stock?.success ? "تم ✓" : "تخطّى"}`,
        });
      },
      onError: (e: Error) =>
        toast({
          title: "فشل التأكيد",
          description: e.message,
          variant: "destructive",
        }),
    });

  const handleCancel = () =>
    cancelMut.mutate(id!, {
      onSuccess: () =>
        toast({
          title: "تم إلغاء المرتجع",
          description: "تم عكس الرصيد والقيد المحاسبي",
        }),
      onError: (e: Error) =>
        toast({
          title: "فشل الإلغاء",
          description: e.message,
          variant: "destructive",
        }),
    });

  if (isLoading) {
    return (
      <div className="flex items-center justify-center h-64">
        <Loader2 className="h-8 w-8 animate-spin" />
      </div>
    );
  }
  if (!cn) {
    return (
      <div className="text-center py-12 text-muted-foreground">
        المرتجع غير موجود
      </div>
    );
  }

  const statusVariant =
    cn.status === "confirmed"
      ? "default"
      : cn.status === "cancelled"
        ? "destructive"
        : "secondary";

  return (
    <div className="space-y-6 animate-fade-in">
      {/* Header */}
      <div className="flex items-center justify-between gap-4 flex-wrap">
        <div className="flex items-center gap-3">
          <Button
            variant="ghost"
            size="icon"
            onClick={() => navigate("/credit-notes")}
          >
            <ArrowRight className="h-5 w-5" />
          </Button>
          <div>
            <h1 className="text-2xl font-bold">
              مرتجع #{cn.credit_note_number}
            </h1>
            <p className="text-sm text-muted-foreground">
              {formatDate(new Date(cn.created_at), { dateStyle: "long" })}
            </p>
          </div>
          <Badge variant={statusVariant} className="text-sm">
            {CREDIT_NOTE_STATUS_LABELS[cn.status] || cn.status}
          </Badge>
        </div>

        {canManage && cn.status === "draft" && (
          <div className="flex gap-2">
            <Button onClick={handleConfirm} disabled={confirmMut.isPending}>
              {confirmMut.isPending ? (
                <Loader2 className="h-4 w-4 ms-2 animate-spin" />
              ) : (
                <CheckCircle className="h-4 w-4 ms-2" />
              )}
              تأكيد المرتجع
            </Button>
          </div>
        )}
        {canManage && cn.status !== "cancelled" && (
          <Button
            variant="outline"
            onClick={handleCancel}
            disabled={cancelMut.isPending}
          >
            {cancelMut.isPending ? (
              <Loader2 className="h-4 w-4 ms-2 animate-spin" />
            ) : (
              <XCircle className="h-4 w-4 ms-2" />
            )}
            إلغاء المرتجع
          </Button>
        )}
      </div>

      {/* Summary cards */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-sm text-muted-foreground">
              العميل
            </CardTitle>
          </CardHeader>
          <CardContent>
            <Link
              to={`/customers/${cn.customers?.id}`}
              className="font-bold hover:text-primary"
            >
              {cn.customers?.name || "—"}
            </Link>
            {cn.customers?.phone && (
              <p className="text-xs text-muted-foreground mt-1">
                {cn.customers.phone}
              </p>
            )}
          </CardContent>
        </Card>

        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-sm text-muted-foreground">
              الفاتورة الأصلية
            </CardTitle>
          </CardHeader>
          <CardContent>
            {cn.invoices ? (
              <Link
                to={`/invoices/${cn.invoices.id}`}
                className="font-bold hover:text-primary flex items-center gap-2"
              >
                <FileText className="h-4 w-4" />
                {cn.invoices.invoice_number}
              </Link>
            ) : (
              "—"
            )}
            {cn.invoices?.total_amount != null && (
              <p className="text-xs text-muted-foreground mt-1">
                إجمالي: {formatMoney(Number(cn.invoices.total_amount))}
              </p>
            )}
          </CardContent>
        </Card>

        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-sm text-muted-foreground">
              قيمة المرتجع
            </CardTitle>
          </CardHeader>
          <CardContent>
            <p className="text-2xl font-bold text-destructive">
              {formatMoney(Number(cn.amount))}
            </p>
          </CardContent>
        </Card>
      </div>

      {/* Reason */}
      {cn.reason && (
        <Card>
          <CardHeader>
            <CardTitle className="text-base">سبب الإرجاع</CardTitle>
          </CardHeader>
          <CardContent>
            <p className="whitespace-pre-wrap text-sm">{cn.reason}</p>
          </CardContent>
        </Card>
      )}

      {/* Items */}
      <Card>
        <CardHeader>
          <CardTitle className="text-base">
            بنود المرتجع ({items.length})
          </CardTitle>
        </CardHeader>
        <CardContent>
          {items.length === 0 ? (
            <div className="flex items-center gap-2 text-sm text-muted-foreground bg-warning/10 p-3 rounded-md">
              <AlertTriangle className="h-4 w-4 text-warning" />
              لا توجد بنود تفصيلية — لن يتم إرجاع المخزون عند التأكيد، فقط القيد
              المالي.
            </div>
          ) : (
            <div className="divide-y">
              {items.map((it: Record<string, any>) => {
                const origQty = it.invoice_items?.quantity;
                const linked = !!it.invoice_item_id;
                return (
                  <div
                    key={it.id}
                    className="py-3 flex items-center justify-between text-sm gap-3"
                  >
                    <div className="flex-1 min-w-0">
                      <p className="font-medium truncate">
                        {it.products?.name || "—"}
                      </p>
                      <div className="flex items-center gap-2 flex-wrap mt-0.5">
                        {it.products?.sku && (
                          <span className="text-xs text-muted-foreground">
                            SKU: {it.products.sku}
                          </span>
                        )}
                        {linked && origQty != null && (
                          <span className="text-[11px] px-1.5 py-0.5 rounded bg-success/10 text-success">
                            مرتبط ببند فاتورة • أصل: {origQty}
                          </span>
                        )}
                        {!linked && (
                          <span className="text-[11px] px-1.5 py-0.5 rounded bg-warning/10 text-warning">
                            غير مرتبط
                          </span>
                        )}
                      </div>
                    </div>
                    <div className="text-end shrink-0">
                      <p>
                        {it.quantity} × {formatNumber(Number(it.unit_price))}
                      </p>
                      <p className="font-bold">
                        {formatMoney(Number(it.total_price))}
                      </p>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </CardContent>
      </Card>

      {/* Journal */}
      <Card>
        <CardHeader>
          <CardTitle className="text-base">القيد المحاسبي</CardTitle>
        </CardHeader>
        <CardContent>
          {journal ? (
            <div className="space-y-2">
              <div className="flex items-center justify-between">
                <span className="text-sm text-muted-foreground">رقم القيد</span>
                <span className="font-mono">{journal.journal_number}</span>
              </div>
              <Separator />
              <div className="flex items-center justify-between">
                <span className="text-sm text-muted-foreground">الحالة</span>
                <Badge variant={journal.is_posted ? "default" : "secondary"}>
                  {journal.is_posted ? "مُرحّل ✓" : "مسودة"}
                </Badge>
              </div>
              <div className="flex items-center justify-between">
                <span className="text-sm text-muted-foreground">التاريخ</span>
                <span>{formatDate(new Date(journal.journal_date))}</span>
              </div>
              <p className="text-xs text-muted-foreground pt-2">
                {journal.description}
              </p>
            </div>
          ) : (
            <p className="text-sm text-muted-foreground">
              لم يتم إنشاء قيد محاسبي بعد. سيتم إنشاؤه تلقائياً عند تأكيد
              المرتجع.
            </p>
          )}
        </CardContent>
      </Card>
    </div>
  );
}
