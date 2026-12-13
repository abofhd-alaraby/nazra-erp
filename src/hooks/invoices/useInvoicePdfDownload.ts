import { useCallback, useState } from 'react';
import { toast } from 'sonner';
import { logErrorSafely } from '@/lib/errorHandler';

/**
 * Download state for one invoice at a time from a list action.
 *
 * The row that asked shows the progress and the failure in place; nothing opens
 * a dialog and nothing navigates. The PDF engine (html2canvas + jsPDF) is
 * imported on demand so the list bundle stays as it is.
 */
export function useInvoicePdfDownload() {
  const [pendingId, setPendingId] = useState<string | null>(null);

  const download = useCallback(async (invoiceId: string) => {
    setPendingId(invoiceId);
    try {
      const { downloadInvoiceV23ById } = await import('@/lib/pdf/invoiceV23/downloadById');
      const fileName = await downloadInvoiceV23ById(invoiceId);
      toast.success(`تم تحميل ${fileName}`);
    } catch (error) {
      logErrorSafely('InvoiceV23Download', error);
      toast.error('تعذر تحميل ملف PDF للفاتورة');
    } finally {
      setPendingId(null);
    }
  }, []);

  return { download, pendingId };
}
