import { resolveReceiptMethod } from '/tmp/j6/supabase/functions/_shared/payment-methods.ts';
const cases: [string, string][] = [["''", ''], ["' '", ' '], ["tab+nl", '\t\n'], ["NBSP", '\u00A0'], ["' cash '", ' cash ']];
for (const [label, v] of cases) {
  const r = resolveReceiptMethod(v);
  console.log(`EDGE input=${label} => ${r.ok ? 'ACCEPTED ' + r.value : 'REFUSED ' + r.code}`);
}
