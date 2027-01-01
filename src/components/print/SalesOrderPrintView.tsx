import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { settingsRepository } from "@/application/queries/settings";
import { salesOrderRepository } from "@/application/queries/sales-orders";

import { PrintTemplate } from "./PrintTemplate";
import { Button } from "@/components/ui/button";
import { Printer, Download, Loader2 } from "@/ui/icons";
import { routePdfRequest } from "@/lib/pdf/routing/routePdfRequest";
import { useTenant } from "@/hooks/useTenant";
import { toast } from "sonner";
import { logErrorSafely } from "@/lib/errorHandler";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

interface SalesOrderPrintViewProps {
  orderId: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

export function SalesOrderPrintView({
  orderId,
  open,
  onOpenChange,
}: SalesOrderPrintViewProps) {
  const [downloading, setDownloading] = useState(false);
  const { tenantId } = useTenant();

  const { data: settings } = useQuery({
    queryKey: ["company-settings"],
    queryFn: () => settingsRepository.getCompany(),
  });

  const { data: order } = useQuery({
    queryKey: ["sales-order-print", orderId],
    queryFn: () => salesOrderRepository.findById(orderId),
    enabled: !!orderId && open,
  });

  const { data: items } = useQuery({
    queryKey: ["sales-order-items-print", orderId],
    queryFn: () => salesOrderRepository.listItems(orderId),
    enabled: !!orderId && open,
  });

  const handlePrint = () => window.print();

  const handleDownloadPDF = async () => {
    if (!order || !items) return;
    setDownloading(true);
    try {
      await routePdfRequest({
        docType: "sales_order",
        data: { ...order, items },
        tenantId:
          tenantId ?? (order as { tenant_id?: string }).tenant_id ?? null,
      });
      toast.success("تم تحميل ملف PDF بنجاح");
    } catch (error) {
      logErrorSafely("SalesOrderPrintView", error);
      toast.error("فشل في إنشاء ملف PDF");
    } finally {
      setDownloading(false);
    }
  };

  if (!order || !items) return null;

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-4xl max-h-[90vh] overflow-y-auto">
        <DialogHeader className="print:hidden">
          <DialogTitle className="flex items-center justify-between">
            <span>معاينة أمر البيع</span>
            <div className="flex gap-2">
              <Button
                variant="outline"
                onClick={handleDownloadPDF}
                disabled={downloading}
              >
                {downloading ? (
                  <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                ) : (
                  <Download className="h-4 w-4 ms-2" />
                )}
                تحميل PDF
              </Button>
              <Button onClick={handlePrint}>
                <Printer className="h-4 w-4 ms-2" />
                طباعة
              </Button>
            </div>
          </DialogTitle>
        </DialogHeader>

        <PrintTemplate
          companyName={settings?.company_name || "شركتي"}
          companyAddress={settings?.address || undefined}
          companyPhone={settings?.phone || undefined}
          companyEmail={settings?.email || undefined}
          taxNumber={settings?.tax_number || undefined}
          logoUrl={settings?.logo_url || undefined}
          primaryColor={settings?.primary_color || undefined}
          secondaryColor={settings?.secondary_color || undefined}
          documentTitle="أمر بيع"
          documentNumber={order.order_number}
          documentDate={order.created_at}
          dueDate={order.delivery_date || undefined}
          customerName={order.customers?.name}
          customerPhone={order.customers?.phone || undefined}
          customerAddress={order.delivery_address || undefined}
          items={items.map((item) => ({
            name: item.products?.name || "منتج",
            quantity: item.quantity,
            unitPrice: Number(item.unit_price),
            discount: item.discount_percentage || 0,
            total: Number(item.total_price),
          }))}
          subtotal={Number(order.subtotal)}
          discount={
            order.discount_amount ? Number(order.discount_amount) : undefined
          }
          tax={order.tax_amount ? Number(order.tax_amount) : undefined}
          total={Number(order.total_amount)}
          notes={order.notes || undefined}
        />
      </DialogContent>
    </Dialog>
  );
}
