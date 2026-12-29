#!/usr/bin/env node
/**
 * H01 — provisioning gate: "does a brand-new company actually get set up?"
 *
 * `supabase db reset` proves the migrations apply. It does not prove the
 * product works after they apply: a new user, one company, one accounting
 * period, a chart of accounts with the right `tenant_id`, one membership.
 * This gate asks that question against a database built from the migrations
 * and fails when any of the four is missing.
 *
 * It is a positive condition, not "zero failures": every check asserts the
 * thing that must exist, so a missing function, a skipped trigger and a
 * silent NULL all fail the same gate.
 *
 * Exit codes — each names a different person to fix it:
 *   0  a new company provisions end to end
 *   1  a hole in this commit: the failing check is named and printed
 *   2  configuration: no database connection was provided
 *   3  connection: a connection was provided and failed
 *   4  the database does not carry H01 (public.provision_tenant missing)
 *
 * What it does NOT prove: that `on_auth_user_created` is attached. It proves
 * the *result* — one user row survived the trigger and the provisioning ran.
 * A trigger that exists but does nothing fails this gate; a trigger that is
 * absent but whose effect arrives another way passes it. That is deliberate:
 * the gate asks about the product, not about the object.
 *
 * A gate that cannot look must never report green.
 *
 * Requires SUPABASE_DB_URL (or the PG* variables). Runs the assertions in
 * `ci_provisioning_check.sql`, which wraps everything in a transaction and
 * rolls it back, so the database is left exactly as it was found.
 */
import { spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const SQL = resolve(__dirname, "ci_provisioning_check.sql");
const OUT = resolve(__dirname, "output/tenant-provisioning-report.json");

function hasConnection() {
  return Boolean(process.env.SUPABASE_DB_URL || process.env.PGHOST || process.env.PGDATABASE);
}

function run() {
  const args = ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-f", SQL];
  if (process.env.SUPABASE_DB_URL) args.push("-d", process.env.SUPABASE_DB_URL);
  // spawnSync مش execFileSync: الـNOTICE بيتكتب على stderr، ونجاح الفحص معناه
  // إن الـNOTICE نفسه هو الدليل — لازم يتقرا في الحالتين.
  const r = spawnSync("psql", args, { encoding: "utf8" });
  return {
    // r.error معناها إن psql نفسه ما اتشغّلش (مش موجود / مش قابل للتنفيذ).
    // ده إعداد ناقص مش عيب في الكوميت — والبند اللي بيتبعت له شخص مختلف.
    spawnError: r.error ? String(r.error.message || r.error) : null,
    code: r.status === null ? 1 : r.status,
    out: `${r.stdout || ""}${r.stderr || ""}`,
  };
}

function report(verdict, detail) {
  try {
    mkdirSync(dirname(OUT), { recursive: true });
    writeFileSync(OUT, JSON.stringify({ verdict, detail, at: new Date().toISOString() }, null, 2));
  } catch {
    /* التقرير مش شرط للبوابة */
  }
}

if (!hasConnection()) {
  console.error("إعدادات: مفيش اتصال قاعدة. اضبط SUPABASE_DB_URL (أو PG*) — البوابة مش هتقول أخضر من غير ما تبص.");
  report("config", "no connection");
  process.exit(2);
}

const { spawnError, code, out } = run();

if (spawnError) {
  console.error("إعدادات: مش قادر أشغّل psql — البوابة مش هتقول أخضر من غير ما تبص.");
  console.error(spawnError);
  report("config", spawnError);
  process.exit(2);
}

const text = out.trim();

if (code === 0) {
  // النجاح لازم يبقى مُعلَن في المخرج. psql بيرجع صفر لو الملف فاضي أو لو
  // التأكيد اتشال — والقيمة الافتراضية هنا كانت بتطمّن من غير ما تبص.
  const line = text.split("\n").find((l) => l.includes("CI PROVISION OK"));
  if (!line) {
    console.error("psql خرج صفر بس مفيش «CI PROVISION OK» في المخرج — بلوك التأكيد ما اشتغلش. البوابة مش هتقول أخضر.");
    report("hole", text.slice(-800));
    process.exit(1);
  }
  console.log(line.replace(/^.*NOTICE:\s*/, ""));
  report("ok", line);
  process.exit(0);
}

const failed = text.match(/CI PROVISION FAILED\s*\[([A-D])\][^"]*/);
if (failed) {
  console.error(`التجهيز ناقص: ${failed[0]}`);
  console.error("كل بند: A مستخدم · B فترة محاسبية · C دليل حسابات · D شركة وعضوية واشتراك.");
  report("hole", failed[0]);
  process.exit(1);
}

if (/function public\.provision_tenant.*does not exist/i.test(text)) {
  console.error("القاعدة مفيهاش H01: public.provision_tenant مش موجود. البوابة بتبني من ميجريشنز المفروض تشيله.");
  report("no-h01", text.slice(-800));
  process.exit(4);
}

if (/could not connect|connection to server|FATAL:|password authentication failed/i.test(text)) {
  console.error("الاتصال فشل:");
  console.error(text.slice(0, 800));
  report("connection", text.slice(0, 800));
  process.exit(3);
}

console.error("التجهيز فشل لسبب مش متصنّف — المخرج كامل:");
console.error(text.slice(0, 1500));
report("hole", text.slice(0, 1500));
process.exit(1);
