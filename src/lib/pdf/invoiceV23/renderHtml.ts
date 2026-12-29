import type { InvoiceV23Data } from "./model";
import { formatMoney, formatRate } from "./model";
import {
  visibleColumns,
  type InvoicePrintSettings,
  type InvoiceColumnId,
} from "./settings";

export function esc(v: unknown): string {
  return String(v ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function cell(
  id: InvoiceColumnId,
  rowNo: number,
  d: InvoiceV23Data,
  i: number,
): string {
  const it = d.items[i];
  if (!it) throw new Error("Invalid invoice row");
  switch (id) {
    case "index":
      return `<td class="c-index num">${rowNo}</td>`;
    case "item":
      return `<td class="c-item">${esc(it.name)}</td>`;
    case "unit":
      return `<td class="c-unit">${esc(it.unit)}</td>`;
    case "quantity":
      return `<td class="c-quantity num">${esc(it.quantity)}</td>`;
    case "price":
      return `<td class="c-price num">${formatMoney(it.price)}</td>`;
    case "total":
      return `<td class="c-total num">${formatMoney(it.total)}</td>`;
  }
}

function table(
  d: InvoiceV23Data,
  s: InvoicePrintSettings,
  rows: number[],
): string {
  const cols = visibleColumns(s.columns);
  const head = cols
    .map((c) => `<th class="c-${c.id}">${esc(c.title)}</th>`)
    .join("");
  const body = rows
    .map((i) => `<tr>${cols.map((c) => cell(c.id, i + 1, d, i)).join("")}</tr>`)
    .join("");
  return `<table class="items"><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table>`;
}

function header(d: InvoiceV23Data, s: InvoicePrintSettings): string {
  const c = d.company;
  const pillParts: string[] = [];
  if (s.header.showAddress && c.address)
    pillParts.push(`<span><b>العنوان:</b> ${esc(c.address)}</span>`);
  if (s.header.showPhone && c.phone)
    pillParts.push(
      `<span><b>الهاتف:</b> <span class="num">${esc(c.phone)}</span></span>`,
    );
  const pill = pillParts.length
    ? `<div class="pill">${pillParts.join('<i class="dot"></i>')}</div>`
    : "";
  const logo =
    s.header.showLogo &&
    c.logoUrl &&
    /^data:image\/(png|jpeg|webp);base64,/.test(c.logoUrl)
      ? `<img class="logo" src="${esc(c.logoUrl)}" alt="" crossorigin="anonymous" />`
      : "";
  const activity =
    s.header.showActivity && c.activity
      ? `<div class="activity">${esc(c.activity)}</div>`
      : "";
  const longNo = d.invoiceNumber.length > 8 ? " long" : "";
  return `<div class="hdr">
  <div class="brand"><div class="brand-top">${logo}<div class="brand-text"><div class="cname">${esc(c.name)}</div>${activity}</div></div>${pill}</div>
  <div class="ncard"><div class="strip">فاتورة مبيعات</div><div class="no num${longNo}">${esc(d.invoiceNumber)}</div><div class="dt"><b>التاريخ:</b><span class="num">${esc(d.date)}</span></div></div>
</div><div class="rule"></div>`;
}

function info(d: InvoiceV23Data, s: InvoicePrintSettings): string {
  const cust = s.sections.customer
    ? `<div class="icard"><h4>بيانات العميل</h4><div class="line"><b>${esc(d.customer.name)}</b><span class="num">${esc(d.customer.phone ?? "")}</span></div></div>`
    : '<div style="flex:1"></div>';
  const pay = s.sections.payment
    ? `<div class="icard"><h4>بيانات الدفع</h4><div class="line"><span><span class="lbl">طريقة الدفع:</span> <b>${esc(d.paymentMethod ?? "—")}</b></span><span><span class="lbl">الاستحقاق:</span> <b class="num">${esc(d.dueDate ?? "—")}</b></span></div></div>`
    : '<div style="flex:1"></div>';
  return `<div class="info">${cust}${pay}</div>`;
}

function bottom(d: InvoiceV23Data, s: InvoicePrintSettings): string {
  const rows: string[] = [
    `<div class="trow"><span>الإجمالي</span><span class="num">${formatMoney(d.subtotal)}</span></div>`,
  ];
  if (s.sections.discountRow)
    rows.push(
      `<div class="trow"><span>الخصم</span><span class="num">${formatMoney(d.discount)}</span></div>`,
    );
  // سطر الضريبة: بمفتاح في إعدادات الطباعة، ومقفول إجباريًا لما المبلغ صفر —
  // «ضريبة 0.00» أسوأ من سطر مش موجود.
  if (s.sections.taxRow && d.tax > 0)
    rows.push(
      `<div class="trow"><span>${d.taxRate > 0 ? `الضريبة ${formatRate(d.taxRate)}%` : "الضريبة"}</span><span class="num">${formatMoney(d.tax)}</span></div>`,
    );
  rows.push(
    `<div class="trow bold"><span>إجمالي الفاتورة</span><span class="num">${formatMoney(d.total)}</span></div>`,
  );
  if (s.sections.paidRow)
    rows.push(
      `<div class="trow"><span>المدفوع</span><span class="num">${formatMoney(d.paid)}</span></div>`,
    );
  rows.push(
    `<div class="remain"><span>المتبقي</span><span class="num">${formatMoney(d.remaining)}</span></div>`,
  );
  const notesText = d.notes ?? s.texts.notes;
  const notes = s.sections.notes
    ? `<div class="notes"><div><h5>ملاحظات</h5><p>${esc(notesText)}</p></div><div><h5>شروط الدفع</h5><p>${esc(s.texts.terms)}</p></div></div>`
    : '<div style="flex:1"></div>';
  const sigs = s.sections.signatures
    ? `<div class="sigs"><div class="sig">${esc(s.texts.sellerSignature)}</div><div class="sig">${esc(s.texts.stamp)}</div><div class="sig">${esc(s.texts.receiverSignature)}</div></div>`
    : "";
  return `<div class="spacer"></div><div class="bottom">${notes}<div class="totals">${rows.join("")}</div></div>${sigs}`;
}

function footer(
  d: InvoiceV23Data,
  s: InvoicePrintSettings,
  page: number,
  total: number,
): string {
  if (!s.sections.footer) return '<div class="foot" style="border:0"></div>';
  const c = d.company;
  const left = [c.name, c.address].filter(Boolean).map(esc).join(" - ");
  const line = c.phone
    ? `${left} | <span class="num">${esc(c.phone)}</span>`
    : left;
  return `<div class="foot"><span>${line}</span><span>صفحة <span class="num">${page}</span> من <span class="num">${total}</span></span></div>`;
}

/** Render explicit A4 sheets; each page carries its own table header and footer. */
export function renderInvoiceV23Html(
  d: InvoiceV23Data,
  s: InvoicePrintSettings,
  pages: number[][],
): string {
  const total = pages.length;
  const sheets = pages.map((rows, p) => {
    const isFirst = p === 0;
    const isLast = p === total - 1;
    const top = isFirst
      ? header(d, s) + info(d, s)
      : `<div class="mini"><span class="mname">${esc(d.company.name)}</span><span>فاتورة مبيعات <b class="num">${esc(d.invoiceNumber)}</b> — <span class="num">${esc(d.date)}</span></span></div>`;
    const tbl = rows.length > 0 || isFirst ? table(d, s, rows) : "";
    const end = isLast ? bottom(d, s) : "";
    return `<section class="sheet${isFirst ? "" : " cont"}${isLast ? " last" : ""}" data-page="${p + 1}">${top}${tbl}${end}${footer(d, s, p + 1, total)}</section>`;
  });
  return `<div class="inv-sheets">${sheets.join("")}</div>`;
}
