import {
  CURRENCY_SUFFIX,
  formatDate,
  formatMoney,
  formatNumber,
} from "@/lib/format";
import React, { memo, useMemo, useState } from "react";
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CardDescription,
} from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { ShoppingCart, CheckCircle, Clock as ClockIcon } from "@/ui/icons";
import { EntityLink } from "@/components/shared/EntityLink";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

const O_PAGE_SIZE = 20;

interface SalesOrder {
  id: string;
  order_number: string;
  created_at: string;
  status: string;
  total_amount: number;
}

export const CustomerTabOrders = memo(function CustomerTabOrders({
  salesOrders,
}: {
  salesOrders: SalesOrder[];
}) {
  const [oPage, setOPage] = useState(1);
  const oTotalPages = Math.max(1, Math.ceil(salesOrders.length / O_PAGE_SIZE));
  const summary = useMemo(() => {
    const total = salesOrders.length;
    const completed = salesOrders.filter(
      (o) => o.status === "completed",
    ).length;
    const pending = salesOrders.filter((o) => o.status === "pending").length;
    const totalAmount = salesOrders.reduce(
      (s, o) => s + Number(o.total_amount || 0),
      0,
    );
    return { total, completed, pending, totalAmount };
  }, [salesOrders]);

  return (
    <Card>
      <CardHeader>
        <CardTitle>أوامر البيع</CardTitle>
        <CardDescription>سجل أوامر البيع للعميل</CardDescription>
      </CardHeader>
      <CardContent>
        {/* Summary Bar */}
        {salesOrders.length > 0 && (
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 mb-4 p-3 rounded-lg bg-muted/50">
            <div className="text-center">
              <p className="text-lg font-bold text-primary">{summary.total}</p>
              <p className="text-3xs text-muted-foreground">إجمالي الأوامر</p>
            </div>
            <div className="text-center">
              <p
                className={`text-lg font-bold ${SURFACE_TONE_CLASS.success.text}`}
              >
                {summary.completed}
              </p>
              <p className="text-3xs text-muted-foreground flex items-center justify-center gap-1">
                <CheckCircle className="h-3 w-3" />
                مكتملة
              </p>
            </div>
            <div className="text-center">
              <p
                className={`text-lg font-bold ${SURFACE_TONE_CLASS.warning.text}`}
              >
                {summary.pending}
              </p>
              <p className="text-3xs text-muted-foreground flex items-center justify-center gap-1">
                <ClockIcon className="h-3 w-3" />
                معلقة
              </p>
            </div>
            <div className="text-center">
              <p className="text-lg font-bold">
                {formatNumber(summary.totalAmount)}
              </p>
              <p className="text-3xs text-muted-foreground">
                إجمالي المبالغ ({CURRENCY_SUFFIX})
              </p>
            </div>
          </div>
        )}

        {salesOrders.length === 0 ? (
          <div className="text-center py-8">
            <ShoppingCart className="h-12 w-12 text-muted-foreground/50 mx-auto mb-4" />
            <p className="text-muted-foreground">لا توجد أوامر بيع</p>
          </div>
        ) : (
          <>
            <div className="space-y-2">
              {salesOrders
                .slice((oPage - 1) * O_PAGE_SIZE, oPage * O_PAGE_SIZE)
                .map((order) => (
                  <div
                    key={order.id}
                    className="flex items-center justify-between p-3 border rounded-lg hover:bg-muted/50 transition-colors"
                  >
                    <div>
                      <EntityLink type="sales-order" id={order.id}>
                        {order.order_number}
                      </EntityLink>
                      <span className="text-muted-foreground me-4 text-sm">
                        {formatDate(order.created_at)}
                      </span>
                    </div>
                    <div className="flex items-center gap-3">
                      <Badge
                        variant={
                          order.status === "completed" ? "default" : "secondary"
                        }
                      >
                        {order.status === "completed"
                          ? "مكتمل"
                          : order.status === "pending"
                            ? "معلق"
                            : order.status}
                      </Badge>
                      <span className="font-bold">
                        {formatMoney(Number(order.total_amount))}
                      </span>
                    </div>
                  </div>
                ))}
            </div>
            {oTotalPages > 1 && (
              <div className="flex items-center justify-center gap-2 mt-4">
                <Button
                  variant="outline"
                  size="sm"
                  disabled={oPage <= 1}
                  onClick={() => setOPage((p) => p - 1)}
                >
                  السابق
                </Button>
                <span className="text-sm text-muted-foreground">
                  {oPage} / {oTotalPages}
                </span>
                <Button
                  variant="outline"
                  size="sm"
                  disabled={oPage >= oTotalPages}
                  onClick={() => setOPage((p) => p + 1)}
                >
                  التالي
                </Button>
              </div>
            )}
          </>
        )}
      </CardContent>
    </Card>
  );
});
