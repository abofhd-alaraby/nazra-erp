import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { CreditCard, TrendingUp, Building2 } from '@/ui/icons';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { formatMoney } from '@/lib/format';


interface RevenueByCurrency {
  currency: string;
  amount: number;
  invoices: number;
}

interface PlatformStats {
  total_tenants: number;
  monthly_revenue: number;
  monthly_invoices: number;
  basic_tier: number;
  professional_tier: number;
  enterprise_tier: number;
  /** الإيراد مقسوم بعملة كل شركة: مجموع بلا عملة مش رقم. */
  monthly_revenue_by_currency?: RevenueByCurrency[];
}

export default function PlatformBillingPage() {
  const { data: stats } = useQuery({
    queryKey: ['platform-stats'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_platform_stats');
      if (error) throw error;
      return data as unknown as PlatformStats;
    },
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-bold">الاشتراكات والفوترة</h1>
        <p className="text-muted-foreground text-sm">إدارة اشتراكات الشركات ومتابعة الإيرادات</p>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="h-10 w-10 rounded-lg bg-primary/10 flex items-center justify-center">
                <Building2 className="h-5 w-5 text-primary" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">إجمالي الشركات</p>
                <p className="text-xl font-bold">{stats?.total_tenants ?? 0}</p>
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="h-10 w-10 rounded-lg bg-success/10 flex items-center justify-center">
                <TrendingUp className="h-5 w-5 text-emerald-500" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">إيرادات الشهر</p>
                <RevenueAmount rows={stats?.monthly_revenue_by_currency ?? []} />
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="h-10 w-10 rounded-lg bg-violet-500/10 flex items-center justify-center">
                <CreditCard className="h-5 w-5 text-violet-500" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">فواتير الشهر</p>
                <p className="text-xl font-bold">{stats?.monthly_invoices ?? 0}</p>
              </div>
            </div>
          </CardContent>
        </Card>
      </div>

      <Card>
        <CardHeader>
          <CardTitle className="text-base">تفاصيل الباقات</CardTitle>
        </CardHeader>
        <CardContent>
          <div className="space-y-4">
            {[
              { label: 'الباقة الأساسية', count: stats?.basic_tier ?? 0, color: 'bg-muted-foreground' },
              { label: 'الباقة الاحترافية', count: stats?.professional_tier ?? 0, color: 'bg-primary' },
              { label: 'الباقة المؤسسية', count: stats?.enterprise_tier ?? 0, color: 'bg-violet-500' },
            ].map((tier) => (
              <div key={tier.label} className="flex items-center justify-between">
                <div className="flex items-center gap-3">
                  <div className={`h-3 w-3 rounded-full ${tier.color}`} />
                  <span className="text-sm">{tier.label}</span>
                </div>
                <span className="font-medium">{tier.count} شركة</span>
              </div>
            ))}
          </div>
        </CardContent>
      </Card>
    </div>
  );
}

/**
 * الإيراد مع عملته. الشركات ممكن تكون بعملات مختلفة، فالمجموع الواحد مش رقم:
 * عملة واحدة تتعرض كما هي، وأكتر من واحدة تتعرض منفصلة ومكتوب إنها مش مجمّعة.
 */
function RevenueAmount({ rows }: { rows: RevenueByCurrency[] }) {
  if (rows.length === 0) {
    return <p className="text-sm font-medium text-muted-foreground">مفيش إيراد في آخر ٣٠ يوم</p>;
  }
  if (rows.length === 1) {
    return (
      <p className="text-xl font-bold">{formatMoney(rows[0].amount, { currency: rows[0].currency })}</p>
    );
  }
  return (
    <div className="space-y-1">
      {rows.map((row) => (
        <p key={row.currency} className="text-xl font-bold">
          {formatMoney(row.amount, { currency: row.currency })}
        </p>
      ))}
      <p className="text-xs font-normal text-muted-foreground">مش مجمّعة — الشركات بعملات مختلفة</p>
    </div>
  );
}
