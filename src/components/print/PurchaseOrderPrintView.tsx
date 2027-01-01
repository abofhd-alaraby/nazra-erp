import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { settingsRepository } from "@/application/queries/settings";
import { purchaseOrderRepository } from "@/application/queries/purchase-orders";

import { PrintTemplate } from "./PrintTemplate";
import { Button } from "@/components/ui/button";
import { Printer, Download, Loader2 } from "@/ui/icons";
import { routePdfRequest } from "@/lib/pdf/routing/routePdfRequest";
import { toast } from "sonner";
import { logErrorSafely } from "@/lib/errorHandler";
import { useTenant } from "@/hooks/useTenant";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

interface PurchaseOrderPrintViewProps {
  orderId: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

export function PurchaseOrderPrintView({
  orderId,
  open,
  onOpenChange,
}: PurchaseOrderPrintViewProps) {
  const [downloading, setDownloading] = useState(false);
  const { tenantId } = useTenant();

  const { data: settings } = useQuery({
    queryKey: ["company-settings"],
    queryFn: () => settingsRepository.getCompany(),
  });

  const { data: order } = useQuery({
    queryKey: ["purchase-order-print", orderId],
    queryFn: () => purchaseOrderRepository.findById(orderId),
    enabled: !!orderId && open,
  });

  const { data: items } = useQuery({
    queryKey: ["purchase-order-items-print", orderId],
    queryFn: () => purchaseOrderRepository.listItems(orderId),
    enabled: !!orderId && open,
  });

  const handlePrint = () => window.print();

  const handleDownloadPDF = async () => {
    if (!order || !items) return;
    setDownloading(true);
    try {
      await routePdfRequest({
        docType: "purchase_order",
        data: { ...order, items },
        tenantId:
          tenantId ?? (order as { tenant_id?: string }).tenant_id ?? null,
      });
      toast.success("تم تحميل ملف PDF بنجاح");
    } catch (error) {
      logErrorSafely("PurchaseOrderPrintView", error);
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
            <span>معاينة أمر الشراء</span>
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
          documentTitle="أمر شراء"
          documentNumber={order.order_number}
          documentDate={order.created_at}
          dueDate={order.expected_date || undefined}
          supplierName={order.suppliers?.name}
          supplierPhone={order.suppliers?.phone || undefined}
          supplierAddress={order.suppliers?.address || undefined}
          items={items.map((item) => ({
            name: item.products?.name || "منتج",
            quantity: item.quantity,
            unitPrice: Number(item.unit_price),
            total: Number(item.total_price),
          }))}
          subtotal={Number(order.subtotal)}
          tax={order.tax_amount ? Number(order.tax_amount) : undefined}
          total={Number(order.total_amount)}
          notes={order.notes || undefined}
        />
      </DialogContent>
    </Dialog>
  );
}
