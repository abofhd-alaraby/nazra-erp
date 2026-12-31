import { useState, useMemo } from "react";
import type { InvoicePaymentMethod } from "../../../supabase/functions/_shared/payment-methods";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Checkbox } from "@/components/ui/checkbox";
import { Badge } from "@/components/ui/badge";
import { useToast } from "@/hooks/use-toast";
import { Loader2, CreditCard, Receipt } from "@/ui/icons";
import { formatDate, formatNumber, formatMoney } from "@/lib/format";

interface Props {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onSuccess: () => void;
  preselectedCustomerId?: string;
}

export default function MultiInvoiceSettlement({
  open,
  onOpenChange,
  onSuccess,
  preselectedCustomerId,
}: Props) {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const [customerId, setCustomerId] = useState(preselectedCustomerId || "");
  const [totalAmount, setTotalAmount] = useState("");
  const [paymentMethod, setPaymentMethod] = useState<string>("cash");
  const [selectedInvoices, setSelectedInvoices] = useState<Set<string>>(
    new Set(),
  );
  const [cashRegisterId, setCashRegisterId] = useState("");

  const { data: customers = [] } = useQuery({
    queryKey: ["customers-settlement"],
    queryFn: async () => {
      const { data } = await supabase
        .from("customers_safe")
        .select("id, name")
        .eq("is_active", true)
        .order("name");
      return data || [];
    },
    enabled: open,
  });

  const { data: cashRegisters = [] } = useQuery({
    queryKey: ["cash-registers-settlement"],
    queryFn: async () => {
      const { data } = await supabase
        .from("cash_registers")
        .select("id, name")
        .eq("is_active", true)
        .order("name");
      return data || [];
    },
    enabled: open,
  });

  const { data: openInvoices = [] } = useQuery({
    queryKey: ["open-invoices-settlement", customerId],
    queryFn: async () => {
      const { data } = await supabase
        .from("invoices")
        .select(
          "id, invoice_number, total_amount, paid_amount, payment_status, due_date",
        )
        .eq("customer_id", customerId)
        .in("payment_status", ["pending", "partial"])
        .order("due_date", { ascending: true, nullsFirst: false });
      return data || [];
    },
    enabled: !!customerId && open,
  });

  const distribution = useMemo(() => {
    const amount = parseFloat(totalAmount) || 0;
    let remaining = amount;
    const result: {
      invoiceId: string;
      invoiceNumber: string;
      allocated: number;
      balance: number;
    }[] = [];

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

  // الدفعات كانت بتتكتب في حلقة: صف لكل فاتورة، كل صف معاملة مستقلة. لو الفاتورة التالتة
  // فشلت، الأوليين كانوا اتحفظوا خلاص والتسوية تبقى نص-نص بلا إشارة. النداء ده معاملة واحدة
  // على القاعدة: يا التسوية كلها، يا ولا حاجة.
  // settle_invoices_atomic موجود على القاعدة المنشورة ومش في types.ts المولّدة من سلسلة
  // الترحيلات في الريبو، فالنداء بتحويل ضيّق بدل تعديل ملف مولّد.
  type SettlementPayload = {
    customer_id: string;
    payment_method: string;
    payment_date: string;
    cash_register_id: string | null;
    reference_number: string | null;
    notes: string | null;
    allocations: { invoice_id: string; amount: number }[];
  };
  type SettlementResult = { total: number; count: number; payments: unknown[] };
  type SettleRpc = (
    fn: "settle_invoices_atomic",
    args: { p_payload: SettlementPayload },
  ) => Promise<{
    data: SettlementResult | null;
    error: { message: string } | null;
  }>;

  const settleMutation = useMutation({
    mutationFn: async () => {
      const allocations = distribution.allocations
        .filter((alloc) => alloc.allocated > 0)
        .map((alloc) => ({
          invoice_id: alloc.invoiceId,
          amount: alloc.allocated,
        }));

      if (allocations.length === 0) {
        throw new Error("NO_ALLOCATIONS: مفيش توزيع صالح");
      }
      if (paymentMethod === "cash" && !cashRegisterId) {
        throw new Error("REGISTER_REQUIRED: التسوية النقدية لازم يكون لها صندوق");
      }

      // تاريخ محلي، مش UTC: بعد ١٠ مساءً بتوقيت القاهرة UTC+2 بيدّي تاريخ بكرة.
      const today = new Date();
      const localDate = [
        today.getFullYear(),
        String(today.getMonth() + 1).padStart(2, "0"),
        String(today.getDate()).padStart(2, "0"),
      ].join("-");

      const payload: SettlementPayload = {
        customer_id: customerId,
        payment_method: paymentMethod,
        payment_date: localDate,
        cash_register_id: paymentMethod === "cash" ? cashRegisterId : null,
        reference_number: null,
        notes: null,
        allocations,
      };

      const settle = supabase.rpc.bind(supabase) as unknown as SettleRpc;
      const { data, error } = await settle("settle_invoices_atomic", {
        p_payload: payload,
      });
      if (error) throw new Error(error.message);
      return data;
    },
    onSuccess: () => {
      toast({ title: "تم تسوية الفواتير بنجاح" });
      queryClient.invalidateQueries({ queryKey: ["payments"] });
      queryClient.invalidateQueries({ queryKey: ["invoices"] });
      queryClient.invalidateQueries({ queryKey: ["customers"] });
      onOpenChange(false);
      onSuccess();
    },
    onError: (error: Error) => {
      toast({
        title: "خطأ في عملية التسوية",
        description: error.message,
        variant: "destructive",
      });
    },
  });

  const toggleInvoice = (id: string) => {
    setSelectedInvoices((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const totalBalance = openInvoices.reduce(
    (s, inv) => s + (Number(inv.total_amount) - Number(inv.paid_amount || 0)),
    0,
  );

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
            <Select
              value={customerId}
              onValueChange={(v) => {
                setCustomerId(v);
                setSelectedInvoices(new Set());
              }}
            >
              <SelectTrigger>
                <SelectValue placeholder="اختر العميل" />
              </SelectTrigger>
              <SelectContent>
                {customers.map((c) => (
                  <SelectItem key={c.id ?? ""} value={c.id ?? ""}>
                    {c.name}
                  </SelectItem>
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
              <Select value={paymentMethod} onValueChange={setPaymentMethod}>
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="cash">نقدي</SelectItem>
                  <SelectItem value="bank_transfer">تحويل بنكي</SelectItem>
                  <SelectItem value="credit">آجل</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>

          {paymentMethod === "cash" && (
            <div>
              <Label>الصندوق *</Label>
              <Select value={cashRegisterId} onValueChange={setCashRegisterId}>
                <SelectTrigger>
                  <SelectValue placeholder="اختر الصندوق" />
                </SelectTrigger>
                <SelectContent>
                  {cashRegisters.map((r) => (
                    <SelectItem key={r.id ?? ""} value={r.id ?? ""}>
                      {r.name}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
              {cashRegisters.length === 0 && (
                <p className="text-xs text-warning mt-1">
                  مفيش صندوق نشط. التسوية النقدية محتاجة صندوق.
                </p>
              )}
            </div>
          )}

          {customerId && openInvoices.length > 0 && (
            <div>
              <div className="flex items-center justify-between mb-2">
                <Label>الفواتير المفتوحة ({openInvoices.length})</Label>
                <Badge variant="outline">
                  إجمالي: {formatMoney(totalBalance)}
                </Badge>
              </div>
              <div className="space-y-2 max-h-[250px] overflow-y-auto border rounded-lg p-2">
                {openInvoices.map((inv) => {
                  const balance =
                    Number(inv.total_amount) - Number(inv.paid_amount || 0);
                  const allocation = distribution.allocations.find(
                    (a) => a.invoiceId === inv.id,
                  );
                  return (
                    <div
                      key={inv.id}
                      className="flex items-center gap-3 p-2 rounded-lg hover:bg-muted/50 transition-colors"
                    >
                      <Checkbox
                        checked={
                          selectedInvoices.size === 0 ||
                          selectedInvoices.has(inv.id)
                        }
                        onCheckedChange={() => toggleInvoice(inv.id)}
                      />
                      <Receipt className="h-4 w-4 text-muted-foreground shrink-0" />
                      <div className="flex-1 min-w-0">
                        <p className="text-sm font-medium">
                          {inv.invoice_number}
                        </p>
                        <p className="text-xs text-muted-foreground">
                          متبقي: {formatNumber(balance)} ج.م
                          {inv.due_date &&
                            ` • استحقاق: ${formatDate(new Date(inv.due_date))}`}
                        </p>
                      </div>
                      {allocation && (
                        <Badge
                          variant="default"
                          className="bg-success/10 text-success shrink-0"
                        >
                          {formatNumber(allocation.allocated)} ج.م
                        </Badge>
                      )}
                    </div>
                  );
                })}
              </div>
              {distribution.remaining > 0 && parseFloat(totalAmount) > 0 && (
                <p className="text-xs text-warning mt-2">
                  متبقي غير موزع: {formatNumber(distribution.remaining)} ج.م
                  (سيُسجل كرصيد للعميل)
                </p>
              )}
            </div>
          )}

          {customerId && openInvoices.length === 0 && (
            <p className="text-center text-muted-foreground py-4">
              لا توجد فواتير مفتوحة لهذا العميل
            </p>
          )}
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={() => onOpenChange(false)}>
            إلغاء
          </Button>
          <Button
            onClick={() => settleMutation.mutate()}
            disabled={
              !customerId ||
              distribution.allocations.length === 0 ||
              (paymentMethod === "cash" && !cashRegisterId) ||
              settleMutation.isPending
            }
          >
            {settleMutation.isPending && (
              <Loader2 className="h-4 w-4 ms-2 animate-spin" />
            )}
            تسوية {distribution.allocations.length} فاتورة
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
