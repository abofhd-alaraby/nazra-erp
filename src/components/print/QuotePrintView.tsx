import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { settingsRepository } from "@/application/queries/settings";
import { useQuoteDetails } from "@/hooks/sales-cycle/useQuotes";
import { PrintTemplate } from "./PrintTemplate";
import { Button } from "@/components/ui/button";
import { Printer, Download, Loader2 } from "@/ui/icons";
import { routePdfRequest } from "@/lib/pdf/routing/routePdfRequest";
import { toast } from "sonner";
import { useTenant } from "@/hooks/useTenant";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

interface QuotePrintViewProps {
  quoteId: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

/** Preview/print for a quote in the unified `quotes` stack. */
export function QuotePrintView({
  quoteId,
  open,
  onOpenChange,
}: QuotePrintViewProps) {
  const [downloading, setDownloading] = useState(false);
  const { tenantId } = useTenant();
  const { header, items } = useQuoteDetails(open ? quoteId : undefined);

  const { data: settings } = useQuery({
    queryKey: ["company-settings"],
    queryFn: () => settingsRepository.getCompany(),
  });

  const quote = header.data;
  const lines = items.data;

  const handlePrint = () => window.print();

  const handleDownloadPDF = async () => {
    if (!quote || !lines) return;
    setDownloading(true);
    try {
      await routePdfRequest({
        docType: "quotation",
        data: {
          ...quote,
          quotation_number: quote.quote_number,
          created_at: quote.quote_date,
          items: lines,
        } as never,
        tenantId: tenantId ?? quote.tenant_id ?? null,
      });
      toast.success("تم تحميل ملف PDF بنجاح");
    } catch (error) {
      console.error("PDF generation error:", error);
      toast.error("فشل في إنشاء ملف PDF");
    } finally {
      setDownloading(false);
    }
  };

  if (!quote || !lines) return null;

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-4xl max-h-[90vh] overflow-y-auto">
        <DialogHeader className="print:hidden">
          <DialogTitle className="flex items-center justify-between">
            <span>معاينة عرض السعر</span>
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
          documentTitle="عرض سعر"
          documentNumber={quote.quote_number}
          documentDate={quote.quote_date}
          dueDate={quote.valid_until || undefined}
          customerName={quote.customers?.name}
          items={(lines ?? []).map((item) => ({
            name: item.products?.name || "منتج",
            quantity: Number(item.quantity),
            unitPrice: Number(item.unit_price),
            discount: item.discount_percentage || 0,
            total: Number(item.total_price),
          }))}
          subtotal={Number(quote.subtotal)}
          discount={
            quote.discount_amount ? Number(quote.discount_amount) : undefined
          }
          tax={quote.tax_amount ? Number(quote.tax_amount) : undefined}
          total={Number(quote.total_amount)}
          notes={quote.notes || undefined}
        />
      </DialogContent>
    </Dialog>
  );
}
