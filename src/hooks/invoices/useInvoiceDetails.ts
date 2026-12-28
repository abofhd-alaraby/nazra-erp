import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";

type Invoice = Database['public']['Tables']['invoices']['Row'];
type Customer = Database['public']['Tables']['customers']['Row'];

export type InvoiceWithCustomer = Invoice & { customers: Customer | null };

export interface PaymentRow {
  id: string; payment_number: string; payment_date: string;
  amount: number; payment_method: string; reference_number: string | null;
}

export interface ActivityRow { id: string; action: string; created_at: string; }

export function useInvoiceDetails(id: string | undefined) {
  const { data: invoice, isLoading: loadingInvoice, error: invoiceError, refetch: refetchInvoice } = useQuery({
    queryKey: ['invoice', id],
    queryFn: async () => {
      if (!id) return null;
      const { data, error } = await supabase
        .from('invoices')
        .select('*, customers(*)')
        .eq('id', id)
        .maybeSingle();
      if (error) throw error;
      return data as InvoiceWithCustomer | null;
    },
    enabled: !!id,
  });

  const { data: invoiceItems = [], error: itemsError, refetch: refetchItems } = useQuery({
    queryKey: ['invoice-items', id],
    queryFn: async () => {
      if (!id) return [];
      const { data, error } = await supabase
        .from('invoice_items')
        .select('*, products(id, name, sku), product_variants(id, name)')
        .eq('invoice_id', id)
        // Same order as the PDF and the print sheet: the invoice's own line order.
        .order('created_at', { ascending: true })
        .order('id', { ascending: true });
      if (error) throw error;
      return data;
    },
    enabled: !!id,
  });

  const { data: payments = [], error: paymentsError, refetch: refetchPayments } = useQuery({
    queryKey: ['invoice-payments', id],
    queryFn: async (): Promise<PaymentRow[]> => {
      if (!id) return [];
      const { data, error } = await supabase
        .from('payments').select('*').eq('invoice_id', id)
        .order('payment_date', { ascending: false });
      if (error) throw error;
      return data as PaymentRow[];
    },
    enabled: !!id,
  });

  const { data: activities = [], error: activitiesError, refetch: refetchActivities } = useQuery({
    queryKey: ['invoice-activities', id],
    queryFn: async (): Promise<ActivityRow[]> => {
      if (!id) return [];
      const { data, error } = await supabase
        .from('activity_logs').select('*')
        .eq('entity_type', 'invoice').eq('entity_id', id)
        .order('created_at', { ascending: false }).limit(20);
      if (error) throw error;
      return data as ActivityRow[];
    },
    enabled: !!id,
  });

  const totalAmount = Number(invoice?.total_amount || 0);
  const paidAmount = Number(invoice?.paid_amount || 0);
  const remainingAmount = totalAmount - paidAmount;
  const paymentProgress = totalAmount > 0 ? (paidAmount / totalAmount) * 100 : 0;
  const isOverdue = invoice?.due_date && new Date(invoice.due_date) < new Date() && invoice.payment_status !== 'paid';

  return {
    invoice, loadingInvoice, invoiceItems, payments, activities,
    totalAmount, paidAmount, remainingAmount, paymentProgress, isOverdue,
    // A failed read is reported: the totals above would otherwise print zero on
    // an invoice that has a real amount.
    errors: {
      invoice: (invoiceError as Error | null) ?? null,
      items: (itemsError as Error | null) ?? null,
      payments: (paymentsError as Error | null) ?? null,
      activities: (activitiesError as Error | null) ?? null,
    },
    refetchAll: () => {
      void refetchInvoice();
      void refetchItems();
      void refetchPayments();
      void refetchActivities();
    },
  };
}
