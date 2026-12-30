import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Progress } from "@/components/ui/progress";
import {
  DollarSign,
  TrendingUp,
  CreditCard,
  Clock,
  Percent,
  BarChart3,
  Timer,
} from "@/ui/icons";
import { formatMoney, formatNumber, formatPercent } from "@/lib/format";

interface SupplierFinancialSummaryProps {
  totalPurchases: number;
  totalPayments: number;
  currentBalance: number;
  creditLimit: number;
  paymentTermsDays: number;
  discountPercentage: number;
  dso?: number | null;
  paymentRatio?: number;
}

const SupplierFinancialSummary = ({
  totalPurchases,
  totalPayments,
  currentBalance,
  creditLimit,
  paymentTermsDays,
  discountPercentage,
  dso,
  paymentRatio: externalPaymentRatio,
}: SupplierFinancialSummaryProps) => {
  const paymentRate =
    externalPaymentRatio ??
    (totalPurchases > 0 ? (totalPayments / totalPurchases) * 100 : 0);
  const creditUsage =
    creditLimit > 0 ? (currentBalance / creditLimit) * 100 : 0;

  const items = [
    {
      icon: TrendingUp,
      label: "إجمالي المشتريات",
      value: `${formatMoney(totalPurchases)}`,
      color: "text-primary",
    },
    {
      icon: CreditCard,
      label: "إجمالي المدفوعات",
      value: `${formatMoney(totalPayments)}`,
      color: "text-success-text",
    },
    {
      icon: DollarSign,
      label: "الرصيد المستحق",
      value: `${formatMoney(currentBalance)}`,
      color: currentBalance > 0 ? "text-destructive-text" : "text-success-text",
    },
    {
      icon: Clock,
      label: "مدة السداد",
      value: paymentTermsDays > 0 ? `${paymentTermsDays} يوم` : "غير محدد",
      color: "text-muted-foreground",
    },
    {
      icon: Percent,
      label: "نسبة الخصم",
      value: `${discountPercentage}%`,
      color: "text-info-text",
    },
    {
      icon: Timer,
      label: "متوسط أيام السداد (DSO)",
      value: dso != null ? `${dso} يوم` : "غير متاح",
      color: "text-muted-foreground",
    },
  ];

  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <DollarSign className="h-5 w-5" />
          الملخص المالي
        </CardTitle>
      </CardHeader>
      <CardContent className="space-y-6">
        <div className="grid grid-cols-2 md:grid-cols-3 gap-4">
          {items.map((item, i) => (
            <div key={i} className="text-center p-3 rounded-lg bg-muted/50">
              <item.icon className={`h-5 w-5 mx-auto mb-1 ${item.color}`} />
              <p className="text-xs text-muted-foreground">{item.label}</p>
              <p className={`text-lg font-bold ${item.color}`}>{item.value}</p>
            </div>
          ))}
        </div>

        {/* نسبة السداد */}
        <div className="space-y-2">
          <div className="flex justify-between text-sm">
            <span className="flex items-center gap-1">
              <BarChart3 className="h-3.5 w-3.5" /> نسبة السداد
            </span>
            <span className="font-medium">
              {formatPercent(paymentRate / 100, 1)}
            </span>
          </div>
          <Progress value={Math.min(paymentRate, 100)} className="h-2" />
        </div>

        {/* استخدام حد الائتمان */}
        {creditLimit > 0 && (
          <div className="space-y-2">
            <div className="flex justify-between text-sm">
              <span>استخدام حد الائتمان</span>
              <span className="font-medium">
                {formatPercent(creditUsage / 100, 1)}
              </span>
            </div>
            <Progress
              value={Math.min(creditUsage, 100)}
              className={`h-2 ${creditUsage >= 80 ? "[&>div]:bg-destructive" : creditUsage >= 50 ? "[&>div]:bg-warning" : ""}`}
            />
            <p className="text-xs text-muted-foreground">
              {formatNumber(currentBalance)} / {formatMoney(creditLimit)}
            </p>
          </div>
        )}
      </CardContent>
    </Card>
  );
};

export default SupplierFinancialSummary;
