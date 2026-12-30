import { useCallback, useRef, useState } from "react";
import { toast } from "sonner";
import { logErrorSafely } from "@/lib/errorHandler";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";
import { moneyOutputDenial } from "@/lib/invoices/moneyAccess";

/**
 * Download state for one invoice at a time from a list action.
 *
 * Money is a field permission, not a screen decoration: a role that may not see
 * invoice amounts must not be able to obtain them as a file either, so the same
 * `useMoneyVisibility` gate the screen uses runs here before anything is built.
 * The progress toast outlives the menu it started from; the row that asked
 * shows it too. The PDF engine (html2canvas + jsPDF) is imported on demand so
 * the list bundle stays as it is, and only one invoice renders at a time because
 * each render is a full A4 rasterisation.
 */
export function useInvoicePdfDownload() {
  const [pendingId, setPendingId] = useState<string | null>(null);
  const inFlight = useRef(false);
  const { moneyAccess } = useMoneyVisibility();

  const download = useCallback(
    async (invoiceId: string) => {
      if (inFlight.current) return;
      const denial = moneyOutputDenial(moneyAccess);
      if (denial) {
        toast.error(denial);
        return;
      }
      inFlight.current = true;
      setPendingId(invoiceId);
      const progress = toast.loading("جاري تجهيز ملف PDF…");
      try {
        const { downloadInvoiceV23ById } =
          await import("@/lib/pdf/invoiceV23/downloadById");
        const fileName = await downloadInvoiceV23ById(invoiceId, moneyAccess);
        toast.success(`تم تحميل ${fileName}`, { id: progress });
      } catch (error) {
        logErrorSafely("InvoiceV23Download", error);
        toast.error("تعذر تحميل ملف PDF للفاتورة", { id: progress });
      } finally {
        inFlight.current = false;
        setPendingId(null);
      }
    },
    [moneyAccess],
  );

  return { download, pendingId };
}
