import { useState } from "react";
import { useNavigate } from "@/lib/router-compat";
import { Card } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  FileText,
  Plus,
  Search,
  Send,
  CheckCircle2,
  XCircle,
  ArrowRight,
} from "@/ui/icons";
import {
  useQuotesList,
  useUpdateQuoteStatus,
  useConvertQuoteToOrder,
} from "@/hooks/sales-cycle/useQuotes";
import { QuoteStatusBadge } from "@/components/sales-cycle/QuoteStatusBadge";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { EmptyState } from "@/components/shared/EmptyState";
import { QuotePrintView } from "@/components/print/QuotePrintView";
import { usePermissions } from "@/hooks/usePermissions";
import { formatDate, formatMoney } from "@/lib/format";

export default function QuotesPage() {
  const { hasPermission } = usePermissions();
  const navigate = useNavigate();
  const [search, setSearch] = useState("");
  const [previewId, setPreviewId] = useState<string | null>(null);
  const { data: rows = [], isLoading, error, refetch } = useQuotesList(search);
  // /quotes rendered canCreate without ever defining it, so the page threw a
  // ReferenceError for every role. The permission is the same one the database checks.
  const canCreate = hasPermission("sales_orders", "create");
  const updateStatus = useUpdateQuoteStatus();
  const convert = useConvertQuoteToOrder();

  const draftCount = rows.filter((r) => r.status === "draft").length;
  const acceptedCount = rows.filter((r) => r.status === "accepted").length;
  const convertedCount = rows.filter((r) => r.status === "converted").length;

  return (
    <div className="container mx-auto p-4 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold flex items-center gap-2">
            <FileText className="h-6 w-6 text-primary" />
            عروض الأسعار
          </h1>
          <p className="text-sm text-muted-foreground">
            إدارة عروض الأسعار وتحويلها لأوامر بيع تلقائياً
          </p>
        </div>
        {canCreate && (
          <Button onClick={() => navigate("/quotes/new")}>
            <Plus className="h-4 w-4 ms-1" /> عرض سعر جديد
          </Button>
        )}
      </div>

      <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">الإجمالي</div>
          <div className="text-2xl font-bold">{rows.length}</div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">مسودات</div>
          <div className="text-2xl font-bold text-warning-text">
            {draftCount}
          </div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">مقبولة</div>
          <div className="text-2xl font-bold text-success-text">
            {acceptedCount}
          </div>
        </Card>
        <Card className="p-4">
          <div className="text-xs text-muted-foreground">محوّلة</div>
          <div className="text-2xl font-bold text-primary">
            {convertedCount}
          </div>
        </Card>
      </div>

      <Card className="p-4">
        <div className="relative mb-4">
          <Search className="absolute start-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
          <Input
            className="pe-9"
            placeholder="ابحث برقم العرض…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
        </div>

        {isLoading ? (
          <div className="text-center py-8 text-muted-foreground">
            جارٍ التحميل…
          </div>
        ) : error ? (
          <ListErrorState error={error} onRetry={() => refetch()} />
        ) : rows.length === 0 ? (
          search ? (
            <EmptyState
              icon={Search}
              title="لا توجد نتائج مطابقة"
              description="جرب تعديل أو مسح البحث."
              action={{
                label: "مسح البحث",
                onClick: () => setSearch(""),
                variant: "outline",
              }}
              compact
            />
          ) : (
            <EmptyState
              icon={FileText}
              title="لا توجد عروض أسعار بعد"
              description="ابدأ بإنشاء أول عرض سعر لعميل."
              action={
                canCreate
                  ? {
                      label: "عرض سعر جديد",
                      onClick: () => navigate("/quotes/new"),
                      icon: Plus,
                    }
                  : undefined
              }
            />
          )
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="text-muted-foreground border-b">
                <tr className="text-start">
                  <th className="p-2">الرقم</th>
                  <th className="p-2">العميل</th>
                  <th className="p-2">التاريخ</th>
                  <th className="p-2">صالح حتى</th>
                  <th className="p-2">الإجمالي</th>
                  <th className="p-2">الحالة</th>
                  <th className="p-2">إجراءات</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr
                    key={r.id}
                    className="border-b hover:bg-muted/30 cursor-pointer"
                    onClick={() => setPreviewId(r.id)}
                  >
                    <td className="p-2 font-mono">{r.quote_number}</td>
                    <td className="p-2">{r.customers?.name ?? "—"}</td>
                    <td className="p-2 text-xs">{formatDate(r.quote_date)}</td>
                    <td className="p-2 text-xs">{formatDate(r.valid_until)}</td>
                    <td className="p-2 font-medium">
                      {formatMoney(r.total_amount)}
                    </td>
                    <td className="p-2">
                      <QuoteStatusBadge status={r.status} />
                    </td>
                    <td className="p-2" onClick={(e) => e.stopPropagation()}>
                      <div className="flex items-center gap-1">
                        <Button
                          size="sm"
                          variant="ghost"
                          className="h-8 px-2"
                          onClick={() => setPreviewId(r.id)}
                        >
                          <FileText className="h-4 w-4 ms-1" /> معاينة
                        </Button>
                        {r.status === "draft" && (
                          <Button
                            size="sm"
                            variant="ghost"
                            className="h-8 px-2"
                            onClick={() =>
                              updateStatus.mutate({ id: r.id, status: "sent" })
                            }
                          >
                            <Send className="h-4 w-4 ms-1" /> إرسال
                          </Button>
                        )}
                        {r.status === "sent" && (
                          <>
                            <Button
                              size="sm"
                              variant="ghost"
                              className="h-8 px-2 text-success-text"
                              onClick={() =>
                                updateStatus.mutate({
                                  id: r.id,
                                  status: "accepted",
                                })
                              }
                            >
                              <CheckCircle2 className="h-4 w-4 ms-1" /> قبول
                            </Button>
                            <Button
                              size="sm"
                              variant="ghost"
                              className="h-8 px-2 text-destructive-text"
                              onClick={() =>
                                updateStatus.mutate({
                                  id: r.id,
                                  status: "rejected",
                                })
                              }
                            >
                              <XCircle className="h-4 w-4 ms-1" /> رفض
                            </Button>
                          </>
                        )}
                        {(r.status === "accepted" || r.status === "sent") && (
                          <Button
                            size="sm"
                            variant="default"
                            className="h-8 px-2"
                            onClick={() => convert.mutate(r.id)}
                            disabled={convert.isPending}
                          >
                            <ArrowRight className="h-4 w-4 ms-1" /> تحويل لأمر
                            بيع
                          </Button>
                        )}
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
      {previewId && (
        <QuotePrintView
          quoteId={previewId}
          open={!!previewId}
          onOpenChange={(o) => !o && setPreviewId(null)}
        />
      )}
    </div>
  );
}
