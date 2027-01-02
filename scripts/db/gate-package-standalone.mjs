#!/usr/bin/env node
// بوابة «الحزمة لازم تقف على رجليها».
//
// كل نداء `schema.name(` جوه ملفات الحزمة لازم يكون:
//   (أ) معرّف في نفس الحزمة  (create [or replace] function schema.name), أو
//   (ب) موجود في كتالوج الدوال المبني من `main` لوحده.
// وإلا الحزمة هتطبق نضيف وتبان خضر، وتفشل أول ما تشتغل — أو تنجح عند صاحبها بس
// لأن الدالة موجودة على المنشورة ومش في المستودع.
//
// الاستخدام:
//   node gate-package-standalone.mjs --patch <file.patch> --catalog fn-main-20270102.json
//   node gate-package-standalone.mjs --sql <file.sql> [--sql <file2.sql>] --catalog ...
//   node gate-package-standalone.mjs --patch <file> --catalog ... --json
//
// الكتالوج: { "public.name(argtypes)": {...} } — مفاتيح fn-bodies.sql.
// الخروج: 0 = كل النداءات ليها تعريف. 1 = فيه نداء بلا تعريف. 2 = مش قادر يقيس.

import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// ---------- selftest: العيوب التلاتة اللي اتصلحت ما ترجعش ----------
function selftest() {
  const dir = mkdtempSync(join(tmpdir(), 'pkg-standalone-'));
  const cases = [];
  const w = (n, b) => writeFileSync(join(dir, n), b);
  try {
    writeFileSync(join(dir, 'catalog.json'), JSON.stringify({ 'public.exists_on_main()': {} }));
    writeFileSync(join(dir, 'legacy.txt'), '# none\n');
    // 1) تعليق وسلسلة فيهما public.x( مش نداءات
    w('noise.sql', "-- public.commented_out(uuid) is not a call\nselect to_regprocedure('public.in_a_string(uuid)');\n");
    // 2) تعريف بلا schema + نداء FROM public.f()
    w('unqualified.sql', 'create or replace function generate_x() returns void as $$ begin end $$ language plpgsql;\n'
      + 'revoke execute on function public.generate_x() from public;\n'
      + 'select * from public.defined_here();\ncreate or replace function public.defined_here() returns int as $$ select 1 $$ language sql;\n');
    // 3) نداء FROM public.f() لدالة مش معرّفة = لازم يفشل
    w('missing.sql', 'select * from public.not_defined_anywhere();\n');
    const run = (file, extra = []) => {
      const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url),
        '--sql', join(dir, file), '--catalog', join(dir, 'catalog.json'),
        '--legacy', join(dir, 'legacy.txt'), ...extra], { encoding: 'utf8' });
      return { code: r.status, out: (r.stdout || '') + (r.stderr || '') };
    };
    const noise = run('noise.sql');
    cases.push(['تعليق مش نداء، والاسم في سلسلة DYNAMIC مش فشل', noise.code === 0 && /DYNAMIC/.test(noise.out)]);
    w('dynamic.sql', "do $$ begin execute format('select public.made_by_format()'); end $$;\n");
    const dyn = run('dynamic.sql');
    cases.push(['ملف فيه EXECUTE/format بيقول DYNAMIC', dyn.code === 0 && /not fully measured/.test(dyn.out)]);
    const unq = run('unqualified.sql');
    cases.push(['تعريف بلا schema معرّف، ونداء FROM public.f() بيتشاف', unq.code === 0]);
    const miss = run('missing.sql');
    cases.push(['نداء FROM public.f() لدالة مش معرّفة بيفشل', miss.code === 1 && /not_defined_anywhere/.test(miss.out)]);
    writeFileSync(join(dir, 'legacy.txt'), 'public.not_defined_anywhere\tمسجّل للاختبار\n');
    cases.push(['والسطر في legacy بيعدّيه', run('missing.sql').code === 0]);
    // كتالوج شبه فاضي = قراءة بايظة، مش قاعدة: خروج 2 مش 1
    writeFileSync(join(dir, 'empty.json'), JSON.stringify({}));
    const empty = spawnSync(process.execPath, [fileURLToPath(import.meta.url), '--sql', join(dir, 'missing.sql'), '--catalog', join(dir, 'empty.json')], { encoding: 'utf8' });
    cases.push(['كتالوج فاضي = خروج 2 مش FAIL', empty.status === 2]);
    // الحزمة كلها: 21 ملف، وكتالوج فيه دالة واحدة = قراءة بايظة مش قاعدة
    const many = [];
    for (let i = 0; i < 21; i++) {
      const f = join(dir, `m${i}.sql`);
      writeFileSync(f, `create function public.f${i}() returns void as $$ $$ language sql;\n`);
      many.push('--sql', f);
    }
    writeFileSync(join(dir, 'one.json'), JSON.stringify({ 'public.exists_on_main()': {} }));
    const small = spawnSync(process.execPath, [fileURLToPath(import.meta.url), ...many, '--catalog', join(dir, 'one.json')], { encoding: 'utf8' });
    cases.push(['حزمة كاملة وكتالوج أصغر منها = خروج 2', small.status === 2]);
    writeFileSync(join(dir, 'bad.json'), 'not json');
    const r2 = spawnSync(process.execPath, [fileURLToPath(import.meta.url),
      '--sql', join(dir, 'missing.sql'), '--catalog', join(dir, 'bad.json')], { encoding: 'utf8' });
    cases.push(['كتالوج مش مقروء = خروج 2 مش 0', r2.status === 2]);
  } catch (e) {
    cases.push([`selftest ran (${e.message})`, false]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  let bad = 0;
  for (const [label, ok] of cases) { console.log(`  ${ok ? 'ok  ' : 'FAIL'}  ${label}`); if (!ok) bad++; }
  console.log(`[gate-package-standalone] selftest: ${cases.length - bad}/${cases.length} assertions held`);
  return bad === 0 ? 0 : 1;
}

const args = process.argv.slice(2);
const opt = { patch: [], sql: [], catalog: null, json: false };
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === '--patch') opt.patch.push(args[++i]);
  else if (a === '--sql') opt.sql.push(args[++i]);
  else if (a === '--catalog') opt.catalog = args[++i];
  else if (a === '--catalog-deployed') opt.catalogDeployed = args[++i];
  else if (a === '--json') opt.json = true;
  else if (a === '--legacy') opt.legacy = args[++i];
  else if (a === '--selftest') opt.selftest = true;
  else { console.error(`unknown argument: ${a}`); process.exit(2); }
}
if (opt.selftest) { process.exit(selftest()); }
if (!opt.catalog || (!opt.patch.length && !opt.sql.length)) {
  console.error('usage: --patch FILE | --sql FILE  ... --catalog CATALOG.json [--json]');
  process.exit(2);
}

// ---------- كتالوج main ----------
let catalog, catalogDeployed = null;
try {
  const raw = JSON.parse(readFileSync(opt.catalog, 'utf8'));
  // نقبل الشكلين: {key: {...}} من fn-main، أو [{key,...}] من مخرج fn-bodies الخام
  const keys = Array.isArray(raw) ? raw.map((r) => r.key) : Object.keys(raw);
  catalog = new Set(keys.filter(Boolean).map((k) => k.slice(0, k.indexOf('('))));
} catch (e) {
  console.error(`COULD NOT MEASURE: catalog unreadable (${opt.catalog}): ${e.message}`);
  process.exit(2);
}
if (opt.catalogDeployed) {
  try {
    const raw = JSON.parse(readFileSync(opt.catalogDeployed, 'utf8'));
    const keys = Array.isArray(raw) ? raw.map((r) => r.key) : Object.keys(raw);
    catalogDeployed = new Set(keys.filter(Boolean).map((k) => k.slice(0, k.indexOf('('))));
  } catch (e) {
    console.error(`COULD NOT MEASURE: deployed catalog unreadable (${opt.catalogDeployed}): ${e.message}`);
    process.exit(2);
  }
}

// ---------- النصوص اللي هتتفحص ----------
// للباتش: سطور مضافة بس (+). للسكربتات: الملف كله.
function textsFromPatch(file) {
  const out = [];
  let current = null;
  let buf = [];
  const flush = () => { if (current) out.push({ file: current, text: buf.join('\n') }); buf = []; current = null; };
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    if (line.startsWith('diff --git ')) { flush(); current = line.slice('diff --git '.length).split(' b/').pop(); continue; }
    if (line.startsWith('+++ ')) continue;
    if (line.startsWith('+')) buf.push(line.slice(1));
  }
  flush();
  return out.map((f) => ({ file: f.file, ...stripNoise(f.text) }));
}
function textsFromSql(file) {
  return [{ file, ...stripNoise(readFileSync(file, 'utf8')) }];
}

// تعليق فيه `public.foo(` أو سلسلة فيها `to_regprocedure('public.foo(uuid)')` مش نداء.
// اتقاسوا على main: ٦ إيجابيات كاذبة كلها من النوع ده قبل التنضيف.
// التعليقات بتتشال خالص (ذكر `public.foo(` في تعليق مش نداء).
// السلاسل النصية **مش بتترمي**: الأسماء اللي جواها بتتجمع لوحدها وتتحسب DYNAMIC — ممكن تكون
// نداء مبني بـEXECUTE format، وممكن تكون to_regprocedure('public.foo(uuid)') اللي هو سؤال عن
// وجود دالة مش نداء. الاتنين مش مقاسين، والحالتين بيتقالوا مش بيتخبّوا.
function stripNoise(text) {
  const noBlock = text.replace(/\/\*[\s\S]*?\*\//g, ' ');
  const code = noBlock.split('\n').map((l) => l.replace(/--.*$/, '')).join('\n');
  const literals = [...code.matchAll(/'(?:[^']|'')*'/g)].map((m) => m[0]);
  const dynamic = /\bEXECUTE\b|\bformat\s*\(/i.test(code);
  return { code: code.replace(/'(?:[^']|'')*'/g, "''"), literals, dynamic };
}

const files = [];
for (const p of opt.patch) files.push(...textsFromPatch(p));
for (const s of opt.sql) files.push(...textsFromSql(s));

// ---------- الاستخراج ----------
// نداء: schema.name( — بس مش التعريف، ومش الأنواع المدمجة.
const CALL_RE = /\b(public|private)\.([a-z_][a-z0-9_]*)\s*\(/g;
// التعريف ممكن ييجي بلا schema: `CREATE OR REPLACE FUNCTION generate_journal_number()` —
// وده اللي خلّى ٣ دوال معرّفة تتحسب مش معرّفة (اتقاس على main).
const DEF_RE = /create\s+(?:or\s+replace\s+)?function\s+(?:(public|private)\.)?([a-z_][a-z0-9_]*)\s*\(/gi;
// أسماء مش دوال: الجداول في from/join/into/update مش بتتكتب بـschema.name( غالبًا،
// لكن الـcast والأنواع ممكن تطلع — بنستبعد اللي بعدها :: أو اللي هي نوع معروف.
const KNOWN_TYPES = new Set(['uuid', 'text', 'jsonb', 'json', 'numeric', 'int', 'integer', 'bigint',
  'boolean', 'bool', 'date', 'timestamptz', 'timestamp', 'void', 'trigger', 'record']);

const calls = new Map();   // "public.name" -> [{file, snippet}]
const defined = new Set(); // "public.name"
const dynamicFiles = [];
const dynamicRefs = new Map();
for (const f of files) if (f.dynamic) dynamicFiles.push(f.file);
for (const { file, code: text, literals } of files) {
  for (const lit of literals) {
    for (const m of lit.matchAll(/(public|private)\.([a-z_][a-z0-9_]*)\s*\(/g)) {
      const key = `${m[1]}.${m[2]}`;
      if (!dynamicRefs.has(key)) dynamicRefs.set(key, []);
      dynamicRefs.get(key).push({ file, line: lit.slice(0, 120) });
    }
  }
  for (const m of text.matchAll(DEF_RE)) {
    const schema = m[1] ? m[1].toLowerCase() : 'public'; // بلا schema = public حسب search_path
    defined.add(`${schema}.${m[2]}`);
  }
  for (const m of text.matchAll(CALL_RE)) {
    const schema = m[1], name = m[2];
    if (KNOWN_TYPES.has(name)) continue;
    const key = `${schema}.${name}`;
    // استبعاد التعريف نفسه: create ... function schema.name(
    // استبعاد مش الدوال: تعريف (create function)، وجدول في insert/update/from/join/table/exists…
    const before = text.slice(Math.max(0, m.index - 48), m.index);
    if (/create\s+(or\s+replace\s+)?function\s+$/i.test(before)) continue;
    // `from public.f(...)` نداء دالة راجعة صفوف، مش جدول — استبعاد `from` هنا كان بيخفي
    // ٣ نداءات مكسورة حقيقية على main. الجداول بتتستبعد لأن الاسم بعدها مش متبوع بـ`(`.
    if (/(\binto|\bupdate|\bjoin|\btable|\bexists|\btruncate|\breferences|\bon)\s*$/i.test(before)) continue;
    if (!calls.has(key)) calls.set(key, []);
    const lineStart = text.lastIndexOf('\n', m.index) + 1;
    const lineEnd = text.indexOf('\n', m.index);
    calls.get(key).push({ file, line: text.slice(lineStart, lineEnd === -1 ? undefined : lineEnd).trim().slice(0, 140) });
  }
}

// ---------- الـlegacy ----------
// نداءات كانت بلا تعريف وقت ما البوابة اتكتبت. مسجّلة بالاسم مع السبب، عشان البوابة تبقى
// حاجزة من أول تشغيل من غير ما تحمّر main في يومها الأول. أي نداء مش في الملف = FAIL.
function readLegacy(path) {
  const map = new Map();
  for (const line of readFileSync(path, 'utf8').split('\n')) {
    const t = line.trim();
    if (!t || t.startsWith('#')) continue;
    const [call, ...rest] = line.split('\t');
    const reason = rest.join(' ').trim();
    map.set(call.trim(), reason);
  }
  return map;
}

// ---------- الحكم ----------
const legacyPath = opt.legacy ?? new URL('./package-standalone-legacy.txt', import.meta.url).pathname;
let legacy;
try {
  legacy = readLegacy(legacyPath);
} catch (e) {
  console.error(`COULD NOT MEASURE: legacy list unreadable (${legacyPath}): ${e.message}`);
  process.exit(2);
}
// الكتالوج اللي بيتقرا ومافيهوش دوال كفاية مش قاعدة — ده قراءة بايظة، والحكم عليها FAIL
// بيحمّل الترحيلات ذنب حاجة مش ذنبها. القاعدة اللي اتبنت من الشجرة دي لازم تحتوي على الأقل كل
// الدوال اللي الشجرة بتعرّفها؛ وأي كتالوج أصغر من كده = خروج ٢، مش فشل.
if (catalog.size === 0) {
  console.error('COULD NOT MEASURE: الكتالوج فاضي (0 دالة) — مش قاعدة، ده ملف مش مقروء.');
  process.exit(2);
}
// الشرط التاني بيتحكم على «الحزمة كلها» بس: الباتش الواحد بيشوف جزء من الشجرة، وكتالوج القاعدة
// الكاملة أكبر منه بطبيعته. القاعدة الكاملة اللي أصغر من الشجرة كلها = قراءة بايظة.
const fullRun = files.length > 20;
if (fullRun && catalog.size < defined.size) {
  console.error(
    `COULD NOT MEASURE: الكتالوج فيه ${catalog.size} دالة، والشجرة بتعرّف ${defined.size}. ` +
      'قاعدة مبنية من الترحيلات دي مش ممكن تكون أقل من الحزمة نفسها — القراءة بايظة، والنتيجة مش قياس.',
  );
  process.exit(2);
}
// الاتجاه التاني (المنشور مقابل main): الفرق 46/17 مقيس ومقبول، فمش بوابة. لكن لو الرقم طلع في
// رتبة تانية، ده مش انحراف — ده قراءة مشكوك فيها، وبتتقال كتحذير بدل ما توقف البوابة على رقم تقديري.
if (opt.catalogDeployed && catalogDeployed) {
  const a = catalog.size, b = catalogDeployed.size;
  const ratio = Math.max(a, b) / Math.max(1, Math.min(a, b));
  if (ratio >= 3) {
    console.log(`WARN: قراءة مشكوك فيها — main فيه ${a} دالة والمنشور ${b}، والنسبة ${ratio.toFixed(1)}×. الفرق المقيس 46/17؛ الرقم ده في رتبة تانية.`);
  }
}

const unresolved = [];
const known = [];
for (const [key, uses] of [...calls].sort()) {
  if (defined.has(key)) continue;                 // معرّفة في الحزمة
  if (catalog.has(key)) continue;                  // موجودة على main
  if (legacy.has(key)) { known.push({ call: key, uses }); continue; }  // دين مسجّل
  unresolved.push({ call: key, uses });
}
// أسماء ظهرت جوه سلسلة ومش معرّفة ولا على main: مش فشل، ومش سليم — DYNAMIC.
const dynamicOnly = [...dynamicRefs].filter(([key]) => !defined.has(key) && !catalog.has(key) && !legacy.has(key));

const result = {
  checked_files: files.map((f) => f.file),
  catalog_functions: catalog.size,
  dynamic_files: dynamicFiles,
  dynamic_refs: dynamicOnly.map(([call, uses]) => ({ call, uses: uses.slice(0, 3) })),
  calls_found: calls.size,
  defined_in_package: [...defined].sort(),
  unresolved,
};

if (opt.json) {
  console.log(JSON.stringify(result, null, 2));
} else {
  console.log(`ملفات مفحوصة: ${files.length} · دوال في كتالوج main: ${catalog.size} · نداءات مختلفة: ${calls.size}`);
  if (!unresolved.length) {
    console.log(dynamicFiles.length || dynamicOnly.length
      ? `PASS (not fully measured): ${dynamicFiles.length} ملف فيه EXECUTE/format و${dynamicOnly.length} اسم ظهر جوه سلسلة ومش معرّف — دول DYNAMIC، مش مقاسين، ومش فشل.`
      : 'PASS: كل نداء ليه تعريف — في الحزمة أو على main أو مسجّل في legacy.');
  } else {
    console.log(`FAIL: ${unresolved.length} نداء بلا تعريف:`);
    for (const u of unresolved) {
      console.log(`  - ${u.call}`);
      for (const use of u.uses.slice(0, 3)) console.log(`      ${use.file}: ${use.line}`);
    }
    console.log('  الحل: عرّف الدالة في نفس الحزمة، أو أضف سطر في package-standalone-legacy.txt بسبب مكتوب.');
  }
  if (dynamicOnly.length) {
    console.log(`  DYNAMIC — ${dynamicOnly.length} اسم جوه سلسلة ومش معرّف (مش مقاس):`);
    for (const [call] of dynamicOnly.slice(0, 10)) console.log(`    ${call}`);
  }
}
process.exit(unresolved.length ? 1 : 0);
