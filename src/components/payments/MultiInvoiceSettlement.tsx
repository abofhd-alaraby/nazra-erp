import { useState, useMemo } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import {
  Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter,
} from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import {
  Select, SelectContent, SelectItem, SelectTrigger, SelectValue,
} from '@/components/ui/select';
import { Checkbox } from '@/components/ui/checkbox';
import { Badge } from '@/components/ui/badge';
import { useToast } from '@/hooks/use-toast';
import { Loader2, CreditCard, Receipt } from '@/ui/icons';
import { formatDate, formatNumber } from '@/lib/format';

interface Props {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onSuccess: () => void;
  preselectedCustomerId?: string;
}

/** ترجمة أكواد فشل settle_invoices_atomic لرسائل عربية. */
const SETTLE_ERRORS: Record<string, string> = {
  SERVICE_ROLE_ONLY: 'الجلسة منتهية — سجّل الدخول من جديد.',
  NO_TENANT: 'مفيش شركة محددة في الجلسة — اختار الشركة الأول.',
  PERMISSION_DENIED: 'مالكش صلاحية «تسجيل الدفعات».',
  CUSTOMER_REQUIRED: 'اختار العميل الأول.',
  NO_ALLOCATIONS: 'مفيش فواتير محددة للتسوية.',
  DUPLICATE_INVOICE: 'نفس الفاتورة متكررة في التوزيع — أعد تحميل الصفحة.',
  INVALID_AMOUNT: 'في توزيع بمبلغ غير صحيح.',
  INVOICE_NOT_FOUND: 'فاتورة من اللي اخترتها مش موجودة — أعد تحميل الصفحة.',
  TENANT_MISMATCH: 'في فاتورة بتاعة شركة تانية — مش مسموح بتسويتها من هنا.',
  CUSTOMER_MISMATCH: 'في فاتورة لعميل تاني — كل التوزيعات لازم تكون لنفس العميل.',
  DOCUMENT_CLOSED: 'في فاتورة ملغية — شيلها من التحديد.',
  AMOUNT_EXCEEDS_DUE: 'التوزيع أكبر من المتبقي على فاتورة — المبالغ اتغيرت، أعد تحميل الصفحة.',
};

function settleErrorMessage(message: string): string {
  const code = Object.keys(SETTLE_ERRORS).find((k) => message.includes(k));
  if (code) return SETTLE_ERRORS[code];
  if (message.includes('duplicate key') || message.includes('23505')) {
    return 'حصل تعارض مع تسوية تانية في نفس اللحظة — أعد المحاولة.';
  }
  return 'تعذّرت التسوية — مفيش أي دفعة اتسجلت. جرّب تاني.';
}

export default function MultiInvoiceSettlement({ open, onOpenChange, onSuccess, preselectedCustomerId }: Props) {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const [customerId, setCustomerId] = useState(preselectedCustomerId || '');
  const [totalAmount, setTotalAmount] = useState('');
  const [paymentMethod, setPaymentMethod] = useState<string>('cash');
  const [cashRegisterId, setCashRegisterId] = useState<string>('');
  const [selectedInvoices, setSelectedInvoices] = useState<Set<string>>(new Set());

  const { data: customers = [] } = useQuery({
    queryKey: ['customers-settlement'],
    queryFn: async () => {
      const { data } = await supabase.from('customers_safe').select('id, name').eq('is_active', true).order('name');
      return data || [];
    },
    enabled: open,
  });

  const { data: openInvoices = [] } = useQuery({
    queryKey: ['open-invoices-settlement', customerId],
    queryFn: async () => {
      const { data } = await supabase
        .from('invoices')
        .select('id, invoice_number, total_amount, paid_amount, payment_status, due_date')
        .eq('customer_id', customerId)
        .in('payment_status', ['pending', 'partial'])
        .order('due_date', { ascending: true, nullsFirst: false });
      return data || [];
    },
    enabled: !!customerId && open,
  });

  const { data: cashRegisters = [] } = useQuery({
    queryKey: ['cash-registers-settlement'],
    queryFn: async () => {
      const { data } = await supabase
        .from('cash_registers')
        .select('id, name')
        .eq('is_active', true)
        .order('name');
      return data || [];
    },
    enabled: open && paymentMethod === 'cash',
  });

  const distribution = useMemo(() => {
    const amount = parseFloat(totalAmount) || 0;
    let remaining = amount;
    const result: { invoiceId: string; invoiceNumber: string; allocated: number; balance: number }[] = [];

    // Sort: selected first, then by due_date
    const sorted = [...openInvoices].sort((a, b) => {
      const aSelected = selectedInvoices.has(a.id) ? 0 : 1;
      const bSelected = selectedInvoices.has(b.id) ? 0 : 1;
      if (aSelected !== bSelected) return aSelected - bSelected;
      return 0;
    });

    for (const inv of sorted) {
      if (remaining <= 0) break;
      if (selectedInvoices.size > 0 && !selectedInvoices.has(inv.id)) continue;

      const balance = Number(inv.total_amount) - Number(inv.paid_amount || 0);
      const allocated = Math.min(remaining, balance);
      result.push({
        invoiceId: inv.id,
        invoiceNumber: inv.invoice_number,
        allocated,
        balance,
      });
      remaining -= allocated;
    }
    return { allocations: result, remaining };
  }, [totalAmount, openInvoices, selectedInvoices]);

  const hasLeftover = distribution.remaining > 0.009;
  const needsRegister = paymentMethod === 'cash' && !cashRegisterId;

  const settleMutation = useMutation({
    mutationFn: async () => {
      // نداء واحد: القاعدة بتسجل الدفعات والقيود في معاملة واحدة، أو مفيش حاجة خالص.
      const { data, error } = await supabase.rpc('settle_invoices_atomic', {
        p_payload: {
          customer_id: customerId,
          payment_method: paymentMethod,
          cash_register_id: paymentMethod === 'cash' ? cashRegisterId || null : null,
          allocations: distribution.allocations
            .filter((a) => a.allocated > 0)
            .map((a) => ({ invoice_id: a.invoiceId, amount: Number(a.allocated.toFixed(2)) })),
        },
      });
      if (error) throw new Error(error.message || 'SETTLE_FAILED');
      return data as { total: number; count: number } | null;
    },
    onSuccess: (data) => {
      toast({
        title: 'تمت التسوية',
        description: data ? `${data.count} دفعة بإجمالي ${formatNumber(Number(data.total))} ج.م` : undefined,
      });
      queryClient.invalidateQueries({ queryKey: ['payments'] });
      queryClient.invalidateQueries({ queryKey: ['invoices'] });
      queryClient.invalidateQueries({ queryKey: ['customers'] });
      queryClient.invalidateQueries({ queryKey: ['cash-registers'] });
      onOpenChange(false);
      onSuccess();
    },
    onError: (err: Error) => {
      toast({ title: 'تعذّرت التسوية', description: settleErrorMessage(err.message), variant: 'destructive' });
    },
  });

  const toggleInvoice = (id: string) => {
    setSelectedInvoices(prev => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id); else next.add(id);
      return next;
    });
  };

  const totalBalance = openInvoices.reduce((s, inv) => s + (Number(inv.total_amount) - Number(inv.paid_amount || 0)), 0);
  const submitBlocked = !customerId
    || distribution.allocations.length === 0
    || hasLeftover
    || needsRegister
    || settleMutation.isPending;

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-lg max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <CreditCard className="h-5 w-5" />
            تسوية فواتير متعددة
          </DialogTitle>
        </DialogHeader>
        <div className="space-y-4">
          <div>
            <Label>العميل *</Label>
            <Select value={customerId} onValueChange={(v) => { setCustomerId(v); setSelectedInvoices(new Set()); }}>
              <SelectTrigger><SelectValue placeholder="اختر العميل" /></SelectTrigger>
              <SelectContent>
                {customers.map(c => (
                  <SelectItem key={c.id ?? ''} value={c.id ?? ''}>{c.name}</SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>

          <div className="grid grid-cols-2 gap-4">
            <div>
              <Label>المبلغ الإجمالي *</Label>
              <Input
                type="number"
                value={totalAmount}
                onChange={(e) => setTotalAmount(e.target.value)}
                placeholder="0"
              />
            </div>
            <div>
              <Label>طريقة الدفع</Label>
              <Select value={paymentMethod} onValueChange={(v) => { setPaymentMethod(v); if (v !== 'cash') setCashRegisterId(''); }}>
                <SelectTrigger><SelectValue /></SelectTrigger>
                <SelectContent>
                  <SelectItem value="cash">نقدي</SelectItem>
                  <SelectItem value="bank_transfer">تحويل بنكي</SelectItem>
                  <SelectItem value="credit">آجل</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>

          {paymentMethod === 'cash' && (
            <div>
              <Label>الصندوق *</Label>
              <Select value={cashRegisterId} onValueChange={setCashRegisterId}>
                <SelectTrigger><SelectValue placeholder="اختر الصندوق" /></SelectTrigger>
                <SelectContent>
                  {cashRegisters.map(r => (
                    <SelectItem key={r.id} value={r.id}>{r.name}</SelectItem>
                  ))}
                </SelectContent>
              </Select>
              {cashRegisters.length === 0 && (
                <p className="text-xs text-warning mt-1">مفيش صندوق مفتوح — افتح صندوق أو غيّر طريقة الدفع.</p>
              )}
            </div>
          )}

          {customerId && openInvoices.length > 0 && (
            <div>
              <div className="flex items-center justify-between mb-2">
                <Label>الفواتير المفتوحة ({openInvoices.length})</Label>
                <Badge variant="outline">إجمالي: {formatNumber(totalBalance)} ج.م</Badge>
              </div>
              <div className="space-y-2 max-h-[250px] overflow-y-auto border rounded-lg p-2">
                {openInvoices.map(inv => {
                  const balance = Number(inv.total_amount) - Number(inv.paid_amount || 0);
                  const allocation = distribution.allocations.find(a => a.invoiceId === inv.id);
                  return (
                    <div key={inv.id} className="flex items-center gap-3 p-2 rounded-lg hover:bg-muted/50 transition-colors">
                      <Checkbox
                        checked={selectedInvoices.size === 0 || selectedInvoices.has(inv.id)}
                        onCheckedChange={() => toggleInvoice(inv.id)}
                      />
                      <Receipt className="h-4 w-4 text-muted-foreground shrink-0" />
                      <div className="flex-1 min-w-0">
                        <p className="text-sm font-medium">{inv.invoice_number}</p>
                        <p className="text-xs text-muted-foreground">
                          متبقي: {formatNumber(balance)} ج.م
                          {inv.due_date && ` • استحقاق: ${formatDate(new Date(inv.due_date))}`}
                        </p>
                      </div>
                      {allocation && (
                        <Badge variant="default" className="bg-success/10 text-success shrink-0">
                          {formatNumber(allocation.allocated)} ج.م
                        </Badge>
                      )}
                    </div>
                  );
                })}
              </div>
              {hasLeftover && (
                <p className="text-xs text-destructive mt-2">
                  متبقي غير موزع: {formatNumber(distribution.remaining)} ج.م — التسوية مش بتسجل رصيد دائن،
                  قلّل المبلغ أو اختار فواتير أكتر.
                </p>
              )}
            </div>
          )}

          {customerId && openInvoices.length === 0 && (
            <p className="text-center text-muted-foreground py-4">لا توجد فواتير مفتوحة لهذا العميل</p>
          )}
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={() => onOpenChange(false)}>إلغاء</Button>
          <Button
            onClick={() => settleMutation.mutate()}
            disabled={submitBlocked}
          >
            {settleMutation.isPending && <Loader2 className="h-4 w-4 ms-2 animate-spin" />}
            تسوية {distribution.allocations.length} فاتورة
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
