// المسار نسبي لملف السكربت نفسه: بيتنقل مع الشيك أوت. مفيش مسار مطلق.
const { resolveReceiptMethod } = await import(
  new URL('../../../supabase/functions/_shared/payment-methods.ts', import.meta.url).href
);
const cases: [string, string][] = [["''", ''], ["' '", ' '], ["tab+nl", '\t\n'], ["NBSP", '\u00A0'], ["' cash '", ' cash ']];
for (const [label, v] of cases) {
  const r = resolveReceiptMethod(v);
  console.log(`EDGE input=${label} => ${r.ok ? 'ACCEPTED ' + r.value : 'REFUSED ' + r.code}`);
}
