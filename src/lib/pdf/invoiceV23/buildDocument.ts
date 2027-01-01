import cairoAsset from "@/assets/invoice-cairo.ttf.asset.json";
import { esc, renderInvoiceV23Html } from "./renderHtml";
import { invoiceV23Css } from "./styles";
import { mountInvoiceDocument } from "./measure";
import { paginateRows, LAYOUT } from "./paginate";
import type { InvoiceV23Data } from "./model";
import type { InvoicePrintSettings } from "./settings";

export interface InvoiceV23Document {
  html: string;
  css: string;
  pageCount: number;
  title: string;
}

export function fullInvoiceHtml(
  body: string,
  css: string,
  title: string,
): string {
  return `<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>${esc(title)}</title><style>${css}</style></head><body>${body}</body></html>`;
}

async function inlineLogo(url: string): Promise<string> {
  if (/^data:image\/(png|jpeg|webp);base64,/.test(url)) return url;
  const parsed = new URL(url, window.location.origin);
  if (!["https:", "http:"].includes(parsed.protocol))
    throw new Error("Invalid logo URL");
  const response = await fetch(parsed.href);
  if (!response.ok) throw new Error("The invoice logo could not be loaded");
  const blob = await response.blob();
  if (!["image/png", "image/jpeg", "image/webp"].includes(blob.type))
    throw new Error("Unsupported invoice logo");
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () =>
      typeof reader.result === "string"
        ? resolve(reader.result)
        : reject(new Error("Invalid logo"));
    reader.onerror = () => reject(new Error("Logo read failed"));
    reader.readAsDataURL(blob);
  });
}

/** One measured, font-embedded document, reused for preview, print and PDF. */
export async function buildInvoiceV23Document(
  data: InvoiceV23Data,
  settings: InvoicePrintSettings,
): Promise<InvoiceV23Document> {
  const response = await fetch(cairoAsset.url);
  if (!response.ok)
    throw new Error("Cairo is unavailable; cannot render the approved invoice");
  const blob = await response.blob();
  const fontUrl = await new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () =>
      typeof reader.result === "string"
        ? resolve(reader.result)
        : reject(new Error("Invalid Cairo font"));
    reader.onerror = () => reject(new Error("Cairo could not be loaded"));
    reader.readAsDataURL(blob);
  });
  const fontCss = `@font-face{font-family:'Cairo';src:url('${fontUrl}') format('truetype');font-weight:100 900;font-display:block;}`;
  const css = fontCss + invoiceV23Css(settings.primaryColor);
  const source: InvoiceV23Data = { ...data, company: { ...data.company } };
  if (source.company.logoUrl)
    source.company.logoUrl = await inlineLogo(source.company.logoUrl);
  const title = `فاتورة ${source.invoiceNumber}`;
  const measureBody = renderInvoiceV23Html(source, settings, [
    source.items.map((_, i) => i),
  ]);
  const { frame, doc } = await mountInvoiceDocument(
    fullInvoiceHtml(measureBody, css, title),
  );
  let pages: number[][];
  try {
    const heights = Array.from(doc.querySelectorAll("tbody tr")).map(
      (r) => r.getBoundingClientRect().height,
    );
    const sheet = doc.querySelector(".sheet");
    const table = doc.querySelector("table");
    const thead = doc.querySelector("thead");
    const bottom = doc.querySelector(".bottom");
    const sigs = doc.querySelector(".sigs");
    const footer = doc.querySelector(".foot");
    if (!sheet || !table || !thead || !bottom || !footer)
      throw new Error("Invoice measurement unavailable");
    const available =
      LAYOUT.pageH - LAYOUT.padBottom - footer.getBoundingClientRect().height;
    const first =
      available -
      (thead.getBoundingClientRect().bottom -
        sheet.getBoundingClientRect().top);
    const cont =
      LAYOUT.pageH -
      LAYOUT.padTop -
      LAYOUT.padBottom -
      LAYOUT.miniHeader -
      thead.getBoundingClientRect().height -
      footer.getBoundingClientRect().height;
    const reserve =
      bottom.getBoundingClientRect().height +
      (sigs?.getBoundingClientRect().height ?? 0) +
      30;
    if (reserve >= cont)
      throw new Error("Invoice notes exceed the printable page height");
    pages = paginateRows(heights, { first, cont, reserve });
  } finally {
    frame.remove();
  }
  const rendered = renderInvoiceV23Html(source, settings, pages);
  // Bake text fitting into the same shared markup; neither output remeasures rows.
  const mounted = await mountInvoiceDocument(
    fullInvoiceHtml(rendered, css, title),
  );
  try {
    return {
      html: mounted.doc.body.innerHTML,
      css,
      pageCount: pages.length,
      title,
    };
  } finally {
    mounted.frame.remove();
  }
}
