import { useQuery } from "@tanstack/react-query";
import { supplierRelationsRepo } from "@/application/queries/supplier-relations";
import { Badge } from "@/components/ui/badge";
import { ShoppingCart, CreditCard } from "@/ui/icons";
import { useNavigate } from "@/lib/router-compat";
import { formatDate, formatMoney } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierQuickHistoryProps {
  supplierId: string;
}

const statusLabels: Record<string, string> = {
  draft: "مسودة",
  pending: "معلق",
  approved: "معتمد",
  completed: "مكتمل",
  cancelled: "ملغي",
};
const statusColors: Record<string, string> = {
  completed: SURFACE_TONE_CLASS.success.soft,
  approved: SURFACE_TONE_CLASS.primary.soft,
  pending: "bg-muted text-muted-foreground",
  draft: "bg-muted text-muted-foreground",
  cancelled: "bg-destructive/10 text-destructive-text",
};

const SupplierQuickHistory = ({ supplierId }: SupplierQuickHistoryProps) => {
  const navigate = useNavigate();

  const { data } = useQuery({
    queryKey: ["supplier-quick-history", supplierId],
    queryFn: async () => {
      const [orders, payments] = await Promise.all([
        supplierRelationsRepo.findPurchaseOrders(supplierId),
        supplierRelationsRepo.findPayments(supplierId),
      ]);
      return {
        orders: orders.slice(0, 3),
        lastPayment: payments[0] || null,
      };
    },
    staleTime: 60000,
  });

  if (!data || (data.orders.length === 0 && !data.lastPayment)) return null;

  return (
    <div className="flex flex-wrap items-center gap-2 text-xs">
      {data.orders.map((o) => (
        <div
          key={o.id}
          className="flex items-center gap-1.5 px-2 py-1 rounded-md bg-muted/50 border cursor-pointer hover:bg-muted transition-colors"
          onClick={() => navigate(`/purchase-orders/${o.id}`)}
        >
          <ShoppingCart className="h-3 w-3 text-muted-foreground" />
          <span className="font-mono text-xs">{o.order_number}</span>
          <Badge
            variant="outline"
            className={`text-3xs px-1 py-0 h-4 ${statusColors[o.status] || ""}`}
          >
            {statusLabels[o.status] || o.status}
          </Badge>
        </div>
      ))}
      {data.lastPayment && (
        <div
          className={`flex items-center gap-1.5 px-2 py-1 rounded-md bg-success/5 border border-success/20`}
        >
          <CreditCard
            className={`h-3 w-3 ${SURFACE_TONE_CLASS.success.text}`}
          />
          <span className="text-muted-foreground">آخر دفعة:</span>
          <span className="font-medium">
            {formatMoney(Number(data.lastPayment.amount))}
          </span>
          <span className="text-muted-foreground">
            {formatDate(data.lastPayment.payment_date)}
          </span>
        </div>
      )}
    </div>
  );
};

export default SupplierQuickHistory;
