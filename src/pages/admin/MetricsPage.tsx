import { useAuth } from '@/hooks/useAuth';
import { EventDispatcherCard } from '@/components/admin/EventDispatcherCard';
import { PdfHealthPanel } from '@/components/admin/PdfHealthPanel';
import { Card, CardContent } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Progress } from '@/components/ui/progress';
import { Skeleton } from '@/components/ui/skeleton';
import { Gauge, Timer, Shield } from 'lucide-react';
import { useSystemMetrics } from '@/hooks/admin';

const MetricsPage = () => {
  const { user } = useAuth();
  const { data, isLoading } = useSystemMetrics(!!user);

  const metrics = data?.metrics ?? [];
  const rateLimitConfigs = data?.rateLimitConfigs ?? [];
  const rateLimitUsage = data?.rateLimitUsage ?? [];

  // API latency rows still feed the average-response summary card
  const apiMetrics = metrics.filter((m) => m.metric_name === 'api_latency');

  const endpointLabels: Record<string, string> = {
    'validate-invoice': 'التحقق من الفاتورة',
    'process-payment': 'معالجة الدفع',
    'stock-movement': 'حركة المخزون',
    'approve-invoice': 'اعتماد الفاتورة',
    'approve-expense': 'اعتماد المصروف',
    'create-journal': 'إنشاء قيد',
    'verify-totp': 'التحقق الثنائي',
  };

  

  return (
    <div className="space-y-6 animate-fade-in">
      <div>
        <h1 className="text-2xl font-bold">مقاييس الأداء والمراقبة</h1>
        <p className="text-muted-foreground">مراقبة أداء النظام وحدود الاستخدام</p>
      </div>

      {isLoading ? (
        <div className="grid grid-cols-2 md:grid-cols-3 gap-4">
          {[1, 2, 3].map((i) => <Skeleton key={i} className="h-28" />)}
        </div>
      ) : (
        <>
          {/* Event Dispatcher Pipeline */}
          <EventDispatcherCard />

          {/* Rate Limits */}
          <div>
            <h2 className="text-lg font-semibold mb-3 flex items-center gap-2">
              <Shield className="h-5 w-5 text-primary" />
              حدود الاستخدام (Rate Limits)
            </h2>
            {rateLimitConfigs.length === 0 ? (
              <Card>
                <CardContent className="py-8 text-center text-muted-foreground">
                  لا توجد حدود استخدام مُعرَّفة
                </CardContent>
              </Card>
            ) : (
              <div className="space-y-3">
                {rateLimitConfigs.map((config) => {
                  const usage = rateLimitUsage.find((u) => u.endpoint === config.endpoint);
                  const remaining = usage?.tokens_remaining ?? config.max_requests;
                  const used = config.max_requests - remaining;
                  const percentage = (used / config.max_requests) * 100;

                  return (
                    <Card key={config.id}>
                      <CardContent className="p-4">
                        <div className="flex items-center justify-between mb-2">
                          <div className="flex items-center gap-2">
                            <Gauge className="h-4 w-4 text-muted-foreground" />
                            <span className="font-medium">
                              {endpointLabels[config.endpoint] || config.endpoint}
                            </span>
                          </div>
                          <span className="text-sm text-muted-foreground">
                            {used} / {config.max_requests} طلب
                          </span>
                        </div>
                        <Progress value={percentage} className="h-2" />
                        <div className="flex items-center justify-between mt-1">
                          <span className="text-xs text-muted-foreground">
                            الفترة: {config.window_seconds} ثانية
                          </span>
                          <Badge variant={percentage > 80 ? 'destructive' : 'secondary'}>
                            {remaining} متبقي
                          </Badge>
                        </div>
                      </CardContent>
                    </Card>
                  );
                })}
              </div>
            )}
          </div>

          {/* System Stats Summary */}
          <div className="grid grid-cols-2 md:grid-cols-3 gap-4">
            <Card>
              <CardContent className="p-4 text-center">
                <Timer className="h-6 w-6 mx-auto mb-2 text-emerald-500" />
                <p className="text-2xl font-bold">
                  {apiMetrics.length > 0
                    ? `${Math.round(apiMetrics.reduce((s, m) => s + m.metric_value, 0) / apiMetrics.length)}ms`
                    : '--'}
                </p>
                <p className="text-xs text-muted-foreground">متوسط الاستجابة</p>
              </CardContent>
            </Card>
            <Card>
              <CardContent className="p-4 text-center">
                <Shield className="h-6 w-6 mx-auto mb-2 text-blue-500" />
                <p className="text-2xl font-bold">{rateLimitConfigs.length}</p>
                <p className="text-xs text-muted-foreground">حدود مُعرَّفة</p>
              </CardContent>
            </Card>
            <Card>
              <CardContent className="p-4 text-center">
                <Gauge className="h-6 w-6 mx-auto mb-2 text-amber-500" />
                <p className="text-2xl font-bold">{rateLimitUsage.length}</p>
                <p className="text-xs text-muted-foreground">مستخدمين نشطين</p>
              </CardContent>
            </Card>
          </div>
        </>
      )}

      <PdfHealthPanel />
    </div>
  );
};

export default MetricsPage;
