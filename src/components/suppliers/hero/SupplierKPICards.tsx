import { useState } from "react";
import { Card, CardContent } from "@/components/ui/card";
import { TrendingUp, CreditCard, Wallet, ShoppingCart } from "@/ui/icons";
import SupplierTimelineDrawer from "./SupplierTimelineDrawer";
import { formatNumber } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierKPICardsProps {
  supplierId: string;
  totalPurchases: number;
  totalPayments: number;
  totalOutstanding: number;
  orderCount: number;
}

type KPIType = "purchases" | "payments" | "outstanding" | "orders";

const SupplierKPICards = ({
  supplierId,
  totalPurchases,
  totalPayments,
  totalOutstanding,
  orderCount,
}: SupplierKPICardsProps) => {
  const [drawerType, setDrawerType] = useState<KPIType | null>(null);

  const kpis: Array<{
    key: KPIType;
    label: string;
    value: string;
    icon: typeof TrendingUp;
    color: string;
  }> = [
    {
      key: "purchases",
      label: "المشتريات",
      value: formatNumber(totalPurchases),
      icon: TrendingUp,
      color: "text-primary",
    },
    {
      key: "payments",
      label: "المدفوعات",
      value: formatNumber(totalPayments),
      icon: CreditCard,
      color: SURFACE_TONE_CLASS.success.text,
    },
    {
      key: "outstanding",
      label: "المستحق",
      value: formatNumber(totalOutstanding),
      icon: Wallet,
      color:
        totalOutstanding > 0
          ? SURFACE_TONE_CLASS.warning.text
          : SURFACE_TONE_CLASS.neutral.text,
    },
    {
      key: "orders",
      label: "الطلبات",
      value: orderCount.toString(),
      icon: ShoppingCart,
      color: SURFACE_TONE_CLASS.primary.text,
    },
  ];

  return (
    <>
      <div className="grid grid-cols-2 md:grid-cols-4 gap-3 mt-5">
        {kpis.map((kpi) => (
          <Card
            key={kpi.key}
            className="bg-background/60 backdrop-blur-sm border-border/50 cursor-pointer hover:shadow-md hover:border-primary/30 transition-all"
            onClick={() => setDrawerType(kpi.key)}
          >
            <CardContent className="p-3 flex items-center gap-3">
              <div className="p-2 rounded-lg bg-muted/50">
                <kpi.icon className={`h-4 w-4 ${kpi.color}`} />
              </div>
              <div>
                <p className={`text-lg font-bold ${kpi.color}`}>{kpi.value}</p>
                <p className="text-xs text-muted-foreground">{kpi.label}</p>
              </div>
            </CardContent>
          </Card>
        ))}
      </div>

      <SupplierTimelineDrawer
        supplierId={supplierId}
        type={drawerType}
        open={!!drawerType}
        onClose={() => setDrawerType(null)}
      />
    </>
  );
};

export default SupplierKPICards;
