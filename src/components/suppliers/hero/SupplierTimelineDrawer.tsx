import { useQuery } from "@tanstack/react-query";
import { supplierRelationsRepo } from "@/application/queries/supplier-relations";
import { Sheet, SheetHeader, SheetTitle } from "@/components/ui/sheet";
import { Badge } from "@/components/ui/badge";
import {
  Loader2,
  ShoppingCart,
  CreditCard,
  Wallet,
  TrendingUp,
} from "@/ui/icons";
import { useNavigate } from "@/lib/router-compat";
import { ResponsiveSheetContent } from "@/components/shared/ResponsiveSheetContent";
import { formatDate, formatMoney } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierTimelineDrawerProps {
  supplierId: string;
  type: "purchases" | "payments" | "outstanding" | "orders" | null;
  open: boolean;
  onClose: () => void;
}

const titles: Record<string, { label: string; icon: typeof TrendingUp }> = {
  purchases: { label: "سجل المشتريات", icon: TrendingUp },
  payments: { label: "سجل المدفوعات", icon: CreditCard },
  outstanding: { label: "المستحقات المعلقة", icon: Wallet },
  orders: { label: "أوامر الشراء", icon: ShoppingCart },
};

const SupplierTimelineDrawer = ({
  supplierId,
  type,
  open,
  onClose,
}: SupplierTimelineDrawerProps) => {
  const navigate = useNavigate();

  const { data: items = [], isLoading } = useQuery({
    queryKey: ["supplier-timeline", supplierId, type],
    queryFn: async () => {
      if (!type) return [];
      if (type === "payments") {
        const payments = await supplierRelationsRepo.findPayments(supplierId);
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        return payments.slice(0, 20).map((p: any) => ({
          id: p.id,
          kind: "payment" as const,
          title: p.payment_number,
          date: p.payment_date,
          amount: Number(p.amount),
          status: "مسدد",
          navigateTo: undefined as string | undefined,
        }));
      }
      // orders / purchases / outstanding
      const orders = await supplierRelationsRepo.findPurchaseOrders(supplierId);
      const filtered =
        type === "outstanding"
          ? orders.filter(
              (o) => o.status === "pending" || o.status === "approved",
            )
          : orders;
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      return filtered.slice(0, 20).map((o: any) => ({
        id: o.id,
        kind: "order" as const,
        title: o.order_number,
        date: o.created_at,
        amount: Number(o.total_amount),
        status:
          o.status === "completed"
            ? "مكتمل"
            : o.status === "approved"
              ? "معتمد"
              : o.status === "pending"
                ? "معلق"
                : o.status,
        navigateTo: `/purchase-orders/${o.id}` as string | undefined,
      }));
    },
    enabled: open && !!type,
  });

  const config = type ? titles[type] : null;
  const Icon = config?.icon || TrendingUp;

  return (
    <Sheet open={open} onOpenChange={(o) => !o && onClose()}>
      <ResponsiveSheetContent
        side="left"
        className="w-full sm:w-[400px]"
        dir="rtl"
      >
        <SheetHeader>
          <SheetTitle className="flex items-center gap-2">
            <Icon className="h-5 w-5" />
            {config?.label}
          </SheetTitle>
        </SheetHeader>
        <div className="mt-4 space-y-2 overflow-auto max-h-[calc(100vh-120px)]">
          {isLoading ? (
            <div className="flex justify-center py-8">
              <Loader2 className="h-6 w-6 animate-spin text-muted-foreground" />
            </div>
          ) : items.length === 0 ? (
            <p className="text-center text-muted-foreground py-8">
              لا توجد بيانات
            </p>
          ) : (
            items.map((item: any) => (
              <div
                key={item.id}
                className={`flex items-center justify-between p-3 rounded-lg border hover:bg-muted/50 transition-colors ${item.navigateTo ? "cursor-pointer" : ""}`}
                onClick={() => item.navigateTo && navigate(item.navigateTo)}
              >
                <div>
                  <p className="font-mono text-sm font-medium">{item.title}</p>
                  <p className="text-xs text-muted-foreground">
                    {formatDate(item.date)}
                  </p>
                </div>
                <div className="text-end">
                  <p
                    className={`font-bold text-sm ${item.kind === "payment" ? SURFACE_TONE_CLASS.success.text : ""}`}
                  >
                    {formatMoney(item.amount)}
                  </p>
                  <Badge variant="outline" className="text-3xs">
                    {item.status}
                  </Badge>
                </div>
              </div>
            ))
          )}
        </div>
      </ResponsiveSheetContent>
    </Sheet>
  );
};

export default SupplierTimelineDrawer;
