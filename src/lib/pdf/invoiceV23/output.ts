import { mountInvoiceDocument } from "./measure";
import {
  MoneyOutputBlocked,
  type MoneyGrant,
} from "@/lib/invoices/moneyAccess";
import { fullInvoiceHtml, type InvoiceV23Document } from "./buildDocument";

/** Print an isolated frame, not the ERP page or a second paper-size toolbar. */
function assertGrant(grant: MoneyGrant): void {
  if (grant?.access !== "allowed")
    throw new MoneyOutputBlocked("no money grant for this invoice output");
}

export async function printInvoiceV23(
  document: InvoiceV23Document,
  grant: MoneyGrant,
): Promise<void> {
  assertGrant(grant);
  const { frame } = await mountInvoiceDocument(
    fullInvoiceHtml(document.html, document.css, document.title),
  );
  const win = frame.contentWindow;
  if (!win) {
    frame.remove();
    throw new Error("Print window unavailable");
  }
  win.addEventListener("afterprint", () => frame.remove(), { once: true });
  win.focus();
  win.print();
  window.setTimeout(() => frame.remove(), 120000);
}

/** Rasterise one explicit sheet at a time using the already installed PDF tools. */
export async function downloadInvoiceV23Pdf(
  document: InvoiceV23Document,
  grant: MoneyGrant,
): Promise<Blob> {
  assertGrant(grant);
  const [{ default: html2canvas }, { jsPDF }] = await Promise.all([
    import("html2canvas"),
    import("jspdf"),
  ]);
  const mounted = await mountInvoiceDocument(
    fullInvoiceHtml(document.html, document.css, document.title),
  );
  try {
    const pdf = new jsPDF({
      orientation: "portrait",
      unit: "mm",
      format: "a4",
      compress: true,
    });
    pdf.setProperties({ title: document.title });
    const sheets = Array.from(
      mounted.doc.querySelectorAll<HTMLElement>(".sheet"),
    );
    for (const [index, sheet] of sheets.entries()) {
      if (index > 0) pdf.addPage("a4", "portrait");
      const canvas = await html2canvas(sheet, {
        scale: 2,
        useCORS: true,
        backgroundColor: "#ffffff",
        logging: false,
      });
      pdf.addImage(canvas.toDataURL("image/png"), "PNG", 0, 0, 210, 297);
      canvas.width = 0;
      canvas.height = 0;
    }
    const blob = pdf.output("blob");
    const url = URL.createObjectURL(blob);
    const link = window.document.createElement("a");
    link.href = url;
    link.download = document.title.replace(/[\\/:*?"<>|]/g, "-") + ".pdf";
    link.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 30000);
    return blob;
  } finally {
    mounted.frame.remove();
  }
}
