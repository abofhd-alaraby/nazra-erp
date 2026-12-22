import { LAYOUT } from './paginate';

/** v23 sheet CSS. Fixed px heights mirror LAYOUT so pagination stays exact. */
export function invoiceV23Css(primary: string): string {
  const L = LAYOUT;
  return `
@page { size: A4 portrait; margin: 0; }
:root { --invoice-border:#e5e7eb; --invoice-paper:#fff; --invoice-ink:#111827; --invoice-body-ink:#1f2937; --invoice-muted:#f3f4f6; --invoice-soft:#f9fafb; --invoice-label:#374151; --invoice-signature:#9ca3af; --invoice-footer:#6b7280; --invoice-brand: ${primary}; }
* { box-sizing: border-box; margin: 0; padding: 0; print-color-adjust: exact; -webkit-print-color-adjust: exact; }
html, body { background: var(--invoice-paper); }
body { font-family: 'Cairo', 'Segoe UI', Tahoma, sans-serif; color: var(--invoice-ink); direction: rtl; }
.inv-sheets { display: flex; flex-direction: column; align-items: center; gap: 16px; padding: 0; }
.sheet { width: 210mm; height: 297mm; background: var(--invoice-paper); overflow: hidden;
  padding: ${L.padTop}px ${L.padX}px ${L.padBottom}px; display: flex; flex-direction: column; position: relative; }
.num { font-variant-numeric: tabular-nums; direction: ltr; unicode-bidi: isolate; }
.sheet > * { flex-shrink: 0; }
.r { color: var(--invoice-brand); }

.hdr { height: 108px; min-width: 0; gap: 20px; display: flex; justify-content: space-between; align-items: flex-start; }
.brand { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; flex: 1 1 auto; min-width: 0; }
.brand-top { display: flex; align-items: center; gap: 10px; min-width: 0; max-width: 100%; }
.brand-text { display: flex; flex-direction: column; align-items: flex-start; flex: 1 1 auto; min-width: 0; max-width: 100%; }
.logo { width: 52px; height: 72px; object-fit: contain; flex: 0 0 auto; }
.cname { font-size: 29px; font-weight: 800; line-height: 1.45; color: var(--invoice-brand); white-space: nowrap; max-width: 100%; }
.activity { font-size: 18px; font-weight: 400; line-height: 1.35; color: var(--invoice-body-ink); white-space: nowrap; max-width: 100%; }
.pill { height: 23px; border: 1px solid var(--invoice-border); background: var(--invoice-muted); border-radius: 4px; padding: 0 18px;
  display: flex; align-items: center; gap: 6px; font-size: 9.5px; color: var(--invoice-ink); white-space: nowrap; max-width: 100%; justify-content: center; }
.pill b { color: var(--invoice-brand); font-weight: 700; }
.pill .dot { width: 3px; height: 3px; background: var(--invoice-ink); display: inline-block; margin: 0 2px; }
.ncard { width: 149px; flex-shrink: 0; border: 1px solid var(--invoice-border); border-radius: 6px; overflow: hidden;  }
.ncard .strip { height: 27px; background: var(--invoice-brand); color: var(--invoice-paper); font-size: 11px; font-weight: 700; display: flex; align-items: center; justify-content: center; }
.ncard .no { height: 46px; display: flex; align-items: center; justify-content: center; font-size: 25px; font-weight: 800; color: var(--invoice-ink); padding: 0 6px; white-space: nowrap; }
.ncard .no.long { font-size: 15px; }
.ncard .dt { height: 24px; border-top: 1px solid var(--invoice-border); background: var(--invoice-soft); display: flex; align-items: center; justify-content: center; font-size: 9.5px; gap: 3px; }
.ncard .dt b { color: var(--invoice-brand); font-weight: 700; }
.rule { height: 3px; background: var(--invoice-brand); margin-top: 8px; }

.info { height: 64px; margin-top: 14px; display: flex; gap: 15px; }
.icard { flex: 1; background: var(--invoice-muted); border-radius: 4px; border-right: 4px solid var(--invoice-brand); padding: 9px 14px 0 12px; }
.icard h4 { font-size: 11px; font-weight: 700; color: var(--invoice-brand); line-height: 1.4; }
.icard .line { margin-top: 9px; display: flex; justify-content: space-between; font-size: 11px; line-height: 1.4; white-space: nowrap; }
.icard .line b { font-weight: 700; }
.icard .lbl { color: var(--invoice-label); }

table.items { width: 100%; border-collapse: collapse; flex-shrink: 0; margin-top: 15px; table-layout: fixed; }
.cont table.items { margin-top: 0; }
table.items th { height: ${L.tableHead}px; background: var(--invoice-brand); color: var(--invoice-paper); font-size: 11px; font-weight: 700; text-align: center; padding: 0 6px; }
table.items td { height: ${L.rowH}px; font-size: 11px; text-align: center; padding: 4px 6px; line-height: 1.35; vertical-align: middle; }
table.items tr:nth-child(even) td { background: var(--invoice-muted); }
table.items .c-item { text-align: right; padding-right: 0; word-break: break-word; }
table.items th.c-item { padding-right: 0; }
table.items .c-index { width: 36px; }
table.items .c-unit { width: 78px; }
table.items .c-quantity { width: 80px; }
table.items .c-price { width: 90px; }
table.items .c-total { width: 92px; font-weight: 700; }
table.items th.c-total { font-weight: 700; }

.mini { height: 44px; margin-bottom: 12px; display: flex; justify-content: space-between; align-items: center; border-bottom: 2px solid var(--invoice-brand); font-size: 11px; }
.mini .mname { font-size: 15px; font-weight: 800; color: var(--invoice-brand); }
.mini b { color: var(--invoice-brand); }

.spacer { flex: 1; min-height: 16px; }
.bottom { min-height: 150px; display: flex; gap: 11px; flex-shrink: 0; }
.notes { flex: 1; border: 1px solid var(--invoice-border); border-radius: 6px; padding: 14px 13px; display: flex; flex-direction: column; justify-content: space-between; }
.notes h5 { font-size: 11px; font-weight: 700; color: var(--invoice-brand); margin-bottom: 6px; }
.notes p { font-size: 10px; line-height: 1.5; color: var(--invoice-body-ink); white-space: pre-wrap; }
.totals { width: 250px; border: 1px solid var(--invoice-border); border-radius: 6px; padding: 0 12px 8px; display: flex; flex-direction: column; justify-content: flex-end; }
.trow { min-height: 27.5px; flex-shrink: 0; display: flex; justify-content: space-between; align-items: center; font-size: 10px; border-bottom: 1px solid var(--invoice-border); padding: 0 6px; }
.trow.bold { font-weight: 700; font-size: 10.5px; }
.remain { margin-top: 3px; height: 40px; line-height: 1.15; flex-shrink: 0; background: var(--invoice-brand); color: var(--invoice-paper); border-radius: 4px; display: flex; justify-content: space-between; align-items: center; padding: 0 12px; font-size: 15px; font-weight: 800; }
.sigs { height: 44px; margin-top: 14px; display: flex; gap: 20px; flex-shrink: 0; }
.sig { flex: 1; border-top: 1px solid var(--invoice-signature); text-align: center; font-size: 10px; padding-top: 9px; color: var(--invoice-body-ink); }
.foot { height: ${L.footer}px; margin-top: auto; flex-shrink: 0; border-top: 1px solid var(--invoice-border); display: flex; justify-content: space-between; align-items: flex-end; font-size: 8.5px; color: var(--invoice-footer); padding-bottom: 2px; }
.sheet.last .foot { margin-top: 0; }

@media print {
  html, body { background: var(--invoice-paper); }
  .inv-sheets { gap: 0; }
  .sheet { break-after: page; page-break-after: always; }
  .sheet:last-child { break-after: auto; page-break-after: auto; }
}
`;
}
