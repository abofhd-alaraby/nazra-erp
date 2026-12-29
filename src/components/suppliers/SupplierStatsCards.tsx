import { Card, CardContent } from "@/components/ui/card";
import {
  ShoppingCart,
  TrendingUp,
  Wallet,
  Calculator,
  Calendar,
  AlertTriangle,
} from "@/ui/icons";
import { format } from "date-fns";
import { ar } from "date-fns/locale";
import { formatMoney } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierStatsCardsProps {
  totalOrders: number;
  totalPurchases: number;
  currentBalance: number;
  averageOrderValue: number;
  lastOrderDate: string | null;
  hasHighBalance?: boolean;
}

const SupplierStatsCards = ({
  totalOrders,
  totalPurchases,
  currentBalance,
  averageOrderValue,
  lastOrderDate,
  hasHighBalance = false,
}: SupplierStatsCardsProps) => {
  const stats = [
    {
      title: "إجمالي الطلبات",
      value: totalOrders.toString(),
      icon: ShoppingCart,
      color: SURFACE_TONE_CLASS.primary.text,
      bgColor: "bg-primary/10",
    },
    {
      title: "إجمالي المشتريات",
      value: `${formatMoney(totalPurchases)}`,
      icon: TrendingUp,
      color: SURFACE_TONE_CLASS.success.text,
      bgColor: "bg-success/10",
    },
    {
      title: "الرصيد الحالي",
      value: `${formatMoney(currentBalance)}`,
      icon: Wallet,
      // The balance number follows the one balance rule (positive = warning,
      // never destructive). `hasHighBalance` still drives the alert glyph, so
      // the card keeps its escalation signal without colouring a balance red.
      color: SURFACE_TONE_CLASS.warning.text,
      bgColor: "bg-warning/10",
      alert: hasHighBalance,
    },
    {
      title: "متوسط قيمة الطلب",
      value: `${formatMoney(averageOrderValue)}`,
      icon: Calculator,
      color: SURFACE_TONE_CLASS.violet.text,
      bgColor: "bg-violet/10",
    },
    {
      title: "آخر طلب",
      value: lastOrderDate
        ? format(new Date(lastOrderDate), "d MMM yyyy", { locale: ar })
        : "لا يوجد",
      icon: Calendar,
      color: SURFACE_TONE_CLASS.neutral.text,
      bgColor: "bg-muted",
    },
  ];

  return (
    <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-5 gap-4">
      {stats.map((stat, index) => (
        <Card key={index} className="relative overflow-hidden">
          <CardContent className="p-4">
            <div className="flex items-start justify-between">
              <div className={`p-2 rounded-lg ${stat.bgColor}`}>
                <stat.icon className={`h-5 w-5 ${stat.color}`} />
              </div>
              {stat.alert && (
                <AlertTriangle
                  className={`h-4 w-4 animate-pulse ${SURFACE_TONE_CLASS.destructive.text}`}
                />
              )}
            </div>
            <div className="mt-3">
              <p className="text-xs text-muted-foreground">{stat.title}</p>
              <p
                className={`text-lg font-bold mt-1 ${stat.alert ? SURFACE_TONE_CLASS.warning.text : ""}`}
              >
                {stat.value}
              </p>
            </div>
          </CardContent>
        </Card>
      ))}
    </div>
  );
};

export default SupplierStatsCards;
