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

// --dir يسمح للاختبار الذاتي إنه يشتغل على مجلد مؤقت: الاختبار مابيلمسش
// supabase/migrations الحقيقي، فمابيتعارضش مع ملفات الفرع المجمّع.
const dirArg = process.argv.indexOf("--dir");
const DIR = dirArg > -1 && process.argv[dirArg + 1] ? process.argv[dirArg + 1] : "supabase/migrations";
// (مراجعة #96) الحارس بيدوّر على **الحزمة** بنسختها من الاسم، مش على رقم تاريخ
// بالحرف: رقم الملف بيتغيّر (اتغيّر مرة من 016000 لـ023000)، والاسم بيفضل.
// الترتيب الزمني بيتحدد من الرقم اللي في أول الاسم بعد ما يتلاقى الملف.
const ANCHOR_SUFFIX = "_w2_d1_dashboard_tenant_scope.sql";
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
const D1 = files.find((f) => f.endsWith(ANCHOR_SUFFIX));
if (!D1) {
  console.error(`W2-D1 single-source: مفيش ترحيل اسمه بينتهي بـ${ANCHOR_SUFFIX} في ${DIR} — مش هخمّن الحزمة`);
  process.exit(2);
}

// (مراجعة #96) رقم ترحيل الحزمة نفسها لازم يكون توقيت صالح: مولّد المصالحة في #99
// بيفكّ الرقم كتوقيت، ورقم زي 20261231016000 (الدقيقة ٦٠) بيطلّع نتيجة غلط أو رفض.
// **الفحص على ترحيل الحزمة بس**: المستودع فيه أرقام أقدم بنفس الشكل (24:00 · 26:10)
// وده بند مستودع قديم مش بند الحزمة دي — بند منفصل، مش هخفي بيه اللي أنا مسؤول عنه.
{
  const m = /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})_/.exec(D1);
  const [, y, mo, d, h, mi, se] = m.map(Number);
  const t = new Date(Date.UTC(y, mo - 1, d, h, mi, se));
  const ok = t.getUTCFullYear() === y && t.getUTCMonth() === mo - 1 && t.getUTCDate() === d
    && t.getUTCHours() === h && t.getUTCMinutes() === mi && t.getUTCSeconds() === se;
  if (!ok) {
    console.error(`::error title=W2-D1 migration stamp::${D1} مش توقيت صالح (${y}-${mo}-${d} ${h}:${mi}:${se})`);
    process.exit(1);
  }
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
