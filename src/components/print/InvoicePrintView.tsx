import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { InvoiceV23Preview } from "./invoiceV23/InvoiceV23Preview";
import {
  buildInvoiceV23Document,
  type InvoiceV23Document,
} from "@/lib/pdf/invoiceV23/buildDocument";
import { toInvoiceV23Data } from "@/lib/pdf/invoiceV23/model";
import { resolveSettings } from "@/lib/pdf/invoiceV23/settings";
import {
  printInvoiceV23,
  downloadInvoiceV23Pdf,
} from "@/lib/pdf/invoiceV23/output";
import { useBrandingLogo } from "@/hooks/useBrandingLogo";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";
import {
  moneyOutputDenial,
  requireMoneyGrant,
} from "@/lib/invoices/moneyAccess";
import { Button } from "@/components/ui/button";
import { Printer, Download, Loader2 } from "@/ui/icons";

import { toast } from "sonner";
import { logErrorSafely } from "@/lib/errorHandler";

import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

interface InvoicePrintViewProps {
  invoiceId: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

export function InvoicePrintView({
  invoiceId,
  open,
  onOpenChange,
}: InvoicePrintViewProps) {
  const [downloading, setDownloading] = useState(false);
  const [printing, setPrinting] = useState(false);
  const [document, setDocument] = useState<InvoiceV23Document | null>(null);
  const [renderError, setRenderError] = useState(false);
  // Money is a field permission: the preview, its print and its PDF are the same
  // amounts the screen hides, so a role without it gets no document at all.
  const { moneyAccess } = useMoneyVisibility();
  const denial = moneyOutputDenial(moneyAccess);

  const {
    data: settings,
    isPending: settingsPending,
    error: settingsError,
  } = useQuery({
    queryKey: ["company-settings"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("company_settings")
        .select("*")
        .maybeSingle();
      if (error) throw error;
      return data;
    },
  });

  const { data: invoice, error: invoiceError } = useQuery({
    queryKey: ["invoice-print", invoiceId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoices")
        .select(`*, customers (name, phone, email)`)
        .eq("id", invoiceId)
        .single();
      if (error) throw error;
      return data;
    },
    enabled: !!invoiceId && open,
  });

  const { data: items, error: itemsError } = useQuery({
    queryKey: ["invoice-items-print", invoiceId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoice_items")
        .select(`*, products (*)`)
        .eq("invoice_id", invoiceId)
        // Same order the download uses, so preview, print and file match.
        .order("created_at", { ascending: true })
        .order("id", { ascending: true });
      if (error) throw error;
      return data;
    },
    enabled: !!invoiceId && open,
  });

  const { logoUrl, isPending: logoPending } = useBrandingLogo(
    settings?.logo_url,
  );
  useEffect(() => {
    let cancelled = false;
    setDocument(null);
    setRenderError(false);
    if (denial || !open || !invoice || !items || settingsPending || logoPending)
      return;
    void buildInvoiceV23Document(
      toInvoiceV23Data(invoice, items, settings, logoUrl),
      resolveSettings(settings),
    )
      .then((result) => {
        if (!cancelled) setDocument(result);
      })
      .catch((error) => {
        if (!cancelled) {
          setRenderError(true);
          logErrorSafely("InvoiceV23", error);
        }
      });
    return () => {
      cancelled = true;
    };
  }, [
    denial,
    open,
    invoice,
    items,
    settings,
    settingsPending,
    logoUrl,
    logoPending,
  ]);

  const handlePrint = async () => {
    if (!document) return;
    setPrinting(true);
    try {
      await printInvoiceV23(document, requireMoneyGrant(moneyAccess));
    } catch (error) {
      logErrorSafely("InvoiceV23Print", error);
      toast.error("تعذرت طباعة الفاتورة");
    } finally {
      setPrinting(false);
    }
  };
  const handleDownloadPDF = async () => {
    if (!document) return;
    setDownloading(true);
    try {
      await downloadInvoiceV23Pdf(document, requireMoneyGrant(moneyAccess));
      toast.success("تم تحميل ملف PDF بنجاح");
    } catch (error) {
      logErrorSafely("InvoiceV23Pdf", error);
      toast.error("فشل في إنشاء ملف PDF");
    } finally {
      setDownloading(false);
    }
  };

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="w-[calc(100%-1rem)] max-w-4xl max-h-[90vh] overflow-y-auto p-3 sm:p-6">
        <DialogHeader className="print:hidden">
          <DialogTitle className="flex flex-wrap items-center justify-between gap-3 pe-5">
            <span>معاينة الفاتورة</span>
            <div className="flex gap-2">
              <Button
                variant="outline"
                onClick={handleDownloadPDF}
                disabled={
                  Boolean(denial) || downloading || !document || printing
                }
              >
                {downloading ? (
                  <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                ) : (
                  <Download className="h-4 w-4 ms-2" />
                )}
                تحميل PDF
              </Button>
              <Button
                onClick={handlePrint}
                disabled={
                  Boolean(denial) || !document || printing || downloading
                }
              >
                <Printer className="h-4 w-4 ms-2" />
                طباعة
              </Button>
            </div>
          </DialogTitle>
        </DialogHeader>

        {denial ? (
          <p role="alert" className="py-12 text-center text-muted-foreground">
            {denial}
          </p>
        ) : document ? (
          <InvoiceV23Preview document={document} />
        ) : renderError || invoiceError || itemsError || settingsError ? (
          <p role="alert" className="py-12 text-center text-destructive">
            تعذر تحميل معاينة الفاتورة
          </p>
        ) : (
          <div role="status" className="flex justify-center py-12">
            <Loader2
              className="size-6 animate-spin"
              aria-label="جاري تجهيز الفاتورة"
            />
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}
