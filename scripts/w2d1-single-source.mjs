#!/usr/bin/env node
/**
 * W2-D1 · مصدر واحد لجسم اللوحة.
 *
 * المشكلة اللي بيمنعها: الحزمة دي بتكتب جسم `get_dashboard_overview` (أو الجسم
 * الداخلي لو فيه غلاف). أي ترحيل أحدث بيعيد تعريف نفس الجسم (مولّد #99 مثلًا)
 * بيلغيها بصمت لو ما اتولّدش من الشجرة اللي فيها الحزمة.
 *
 * الحكم: كل تعريف لاحق للجسم لازم يشيل علامات D1 نفسها. لو شال تعريف تاني —
 * أو فيه أكتر من تعريف لاحق لنفس الهدف — الترحيل مرفوض، والرسالة بتقول الملفات.
 *
 * الاستخدام: node scripts/w2d1-single-source.mjs   (بيشتغل من جذر المستودع)
 */
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const DIR = "supabase/migrations";
const D1 = "20261231016000_w2_d1_dashboard_tenant_scope.sql";
const TARGETS = [
  { name: "get_dashboard_overview", re: /create\s+(or\s+replace\s+)?function\s+public\.get_dashboard_overview\s*\(/gi },
  { name: "_money_impl_get_dashboard_overview", re: /create\s+(or\s+replace\s+)?function\s+public\._money_impl_get_dashboard_overview\s*\(/gi },
];
// العلامات اللي الحزمة بتضيفها. الجسم النهائي لازم يشيلها كلها.
const MARKERS = [
  { label: "فلتر شركة البنود", re: /ii\.tenant_id\s*=\s*v_tenant/ },
  { label: "علامة الاتساق", re: /'integrity'/ },
];

const files = readdirSync(DIR).filter((f) => f.endsWith(".sql")).sort();
if (!files.includes(D1)) {
  console.error(`W2-D1 single-source: مفيش ${D1} في ${DIR}`);
  process.exit(2);
}

const later = files.filter((f) => f > D1);
const findings = [];
const problems = [];

for (const f of later) {
  const text = readFileSync(join(DIR, f), "utf8");
  for (const t of TARGETS) {
    t.re.lastIndex = 0;
    if (!t.re.test(text)) continue;
    const missing = MARKERS.filter((m) => !m.re.test(text)).map((m) => m.label);
    findings.push({ file: f, target: t.name, ok: missing.length === 0, missing });
    if (missing.length) problems.push(`${f} بيعيد تعريف ${t.name} من غير: ${missing.join(" · ")}`);
  }
}

// أكتر من تعريف لاحق لنفس الهدف = ترتيب غامض، حتى لو الاتنين شايلين العلامات.
for (const t of TARGETS) {
  const same = findings.filter((x) => x.target === t.name);
  if (same.length > 1) problems.push(`أكتر من تعريف لاحق لـ${t.name}: ${same.map((x) => x.file).join(" · ")} — مصدر مش واحد`);
}

if (findings.length) {
  console.log("W2-D1 single-source: تعريفات لاحقة للجسم:");
  for (const x of findings) console.log(`  ${x.ok ? "OK  " : "BAD "} ${x.file} → ${x.target}${x.missing.length ? " · ناقص: " + x.missing.join(" · ") : ""}`);
} else {
  console.log("W2-D1 single-source: مفيش تعريف لاحق لجسم اللوحة — الجسم النهائي هو جسم D1");
}

if (problems.length) {
  for (const p of problems) console.error(`::error title=W2-D1 single-source::${p}`);
  console.error("W2-D1 single-source: مرفوض — الجسم النهائي مش مضمون إنه جسم D1");
  process.exit(1);
}
console.log("W2-D1 single-source: تمام");
