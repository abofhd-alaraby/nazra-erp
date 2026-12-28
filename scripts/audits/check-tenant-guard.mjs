#!/usr/bin/env node
/**
 * H01 — tenant write-guard coverage gate.
 *
 * H01 attaches `trg_tenant_write_guard` to every company table that carries a
 * `tenant_id`, and its own check proves the coverage at install time. That
 * check cannot protect a table that arrives in a later migration: nothing
 * re-runs H01, so a new tenant table would silently be writable while its
 * company sits in read_only.
 *
 * This gate runs the same question at CI / pre-deploy time, against a database
 * built from the migrations, and fails when any table is uncovered. The list of
 * exempt tables is not duplicated here — it is read from
 * `private.tenant_guard_exempt`, which the package creates and seeds, so the
 * two checks cannot drift apart.
 *
 * The gate asks who can write before it asks what stops them. A table whose
 * write privileges are already revoked from `authenticated` and `anon` is not
 * protected by a trigger; a trigger there is shape, not protection. And a table
 * with a trigger and a wide grant is protected by nothing at all. Checking for
 * the mechanism instead of the protection reports wrong in both directions, so
 * the classification is: exposure (who can write) first, guard second.
 *
 * Exit codes — each one names a different person to fix it:
 *   0  every company table is guarded (insert/update/delete AND truncate)
 *   1  a hole in this commit: the tables are printed and written to the report
 *   2  configuration: no database connection was provided (add it)
 *   3  connection: a connection was provided and failed (diagnosis printed)
 *   4  the database does not carry H01 (private.tenant_guard_exempt missing)
 *
 * A gate that cannot look must never report green, so every non-zero code is a
 * failed check. 2 and 3 are split because "someone forgot a setting" and "the
 * database is unreachable" are fixed by different people.
 *
 * Requires SUPABASE_DB_URL (or the PG* variables).
 */
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const OUT = resolve(__dirname, "output/tenant-guard-report.json");

function psql(sql) {
  // psql does not read SUPABASE_DB_URL on its own; pass it as the connection
  // string. PG* variables are honoured by psql directly when it is absent.
  const args = ["-X", "-q", "-t", "-A", "-F", "\t"];
  if (process.env.SUPABASE_DB_URL) args.push("-d", process.env.SUPABASE_DB_URL);
  args.push("-c", sql);
  return execFileSync("psql", args, { encoding: "utf8", env: process.env }).trim();
}

function connectionReady() {
  return Boolean(process.env.SUPABASE_DB_URL || process.env.PGHOST || process.env.PGDATABASE);
}

function fail(code, message) {
  console.error(`tenant-guard: ${message}`);
  process.exit(code);
}

if (!connectionReady()) {
  fail(
    2,
    "إعدادات: مفيش اتصال قاعدة. اضبط SUPABASE_DB_URL (أو PG*) — البوابة مش هتقول أخضر من غير ما تبص.",
  );
}

let hasExempt;
try {
  hasExempt = psql("select to_regclass('private.tenant_guard_exempt') is not null");
} catch (error) {
  fail(3, `الاتصال فشل: ${String(error.message).split("\n")[0]}`);
}

if (hasExempt !== "t") {
  fail(
    4,
    "القاعدة مفيهاش private.tenant_guard_exempt — حزمة H01 مش منطبقة عليها، فالفحص مش قادر يقول حاجة.",
  );
}

const CLASSIFY_SQL = `
select c.relname
       || E'\\t' || (case when exists (
            select 1 from pg_trigger t
             where t.tgrelid = c.oid
               and t.tgname = 'trg_tenant_write_guard'
               and not t.tgisinternal
          ) then 't' else 'f' end)
       || E'\\t' || (case when to_regrole('authenticated') is null then 'f'
            when has_table_privilege('authenticated', c.oid, 'INSERT')
              or has_table_privilege('authenticated', c.oid, 'UPDATE')
              or has_table_privilege('authenticated', c.oid, 'DELETE')
              or has_table_privilege('authenticated', c.oid, 'TRUNCATE')
            then 't' else 'f' end)
       || E'\\t' || (case when to_regrole('anon') is null then 'f'
            when has_table_privilege('anon', c.oid, 'INSERT')
              or has_table_privilege('anon', c.oid, 'UPDATE')
              or has_table_privilege('anon', c.oid, 'DELETE')
              or has_table_privilege('anon', c.oid, 'TRUNCATE')
            then 't' else 'f' end)
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a on a.attrelid = c.oid
 where n.nspname = 'public'
   and c.relkind = 'r'
   and a.attname = 'tenant_id'
   and a.attnum > 0
   and not a.attisdropped
   and not exists (select 1 from private.tenant_guard_exempt e where e.table_name = c.relname)
 order by c.relname`;

const NO_TRUNCATE_SQL = `
select c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_trigger t on t.tgrelid = c.oid
 where n.nspname = 'public'
   and t.tgname = 'trg_tenant_write_guard'
   and not t.tgisinternal
   and (t.tgtype & 32) = 0
 order by c.relname`;

const rows = (sql) => {
  const out = psql(sql);
  return out ? out.split("\n").filter(Boolean) : [];
};

const classified = rows(CLASSIFY_SQL).map((line) => {
  const [table, hasTrigger, authWrite, anonWrite] = line.split("\t");
  const exposed = authWrite === "t" || anonWrite === "t";
  return { table, hasTrigger: hasTrigger === "t", authWrite: authWrite === "t", anonWrite: anonWrite === "t", exposed };
});

const exposed = classified.filter((r) => r.exposed);
const unguarded = exposed.filter((r) => !r.hasTrigger).map((r) => r.table);
const protectedTables = exposed.filter((r) => r.hasTrigger).map((r) => r.table);
const shapeOnly = classified.filter((r) => !r.exposed && r.hasTrigger).map((r) => r.table);
const noTruncate = rows(NO_TRUNCATE_SQL).filter((t) => protectedTables.includes(t));
const exempt = Number(psql("select count(*) from private.tenant_guard_exempt"));
const tenantTables = classified.length;

const report = {
  generated_at: new Date().toISOString(),
  tenant_tables: tenantTables,
  write_exposed: exposed.length,
  protected_by_trigger: protectedTables,
  shape_only_trigger: shapeOnly,
  unguarded_tables: unguarded,
  truncate_not_covered: noTruncate,
  exempt_tables: exempt,
  passed: unguarded.length === 0 && noTruncate.length === 0,
};

mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, `${JSON.stringify(report, null, 2)}\n`);

if (!report.passed) {
  if (unguarded.length) {
    console.error(
      `tenant-guard: جداول الشركة يقدر يكتب فيها ومفيش حارس (${unguarded.length}): ${unguarded.join(", ")}`,
    );
  }
  if (noTruncate.length) {
    console.error(`tenant-guard: حارس الكتابة مش بيغطي TRUNCATE على (${noTruncate.length}): ${noTruncate.join(", ")}`);
  }
  console.error("tenant-guard: الحل — غطّي الجدول بالتريجر، أو اسحب صلاحيات الكتابة منه، أو ضيفه لـprivate.tenant_guard_exempt بسبب مكتوب.");
  process.exit(1);
}

console.log(
  `tenant-guard: OK — ${tenantTables} جدول شركة: ${protectedTables.length} الكتابة مفتوحة ومحمية بالتريجر · `
  + `${shapeOnly.length} الكتابة مقفولة بالصلاحيات فالتريجر شكل · ${exempt} مستثنى بسبب مكتوب · صفر ثغرة. التقرير: ${OUT}`,
);
// الأسماء، مش العدد: رقم من غير أسماء بيخلّي اللي بيقرا يفتح JSON أو يخمّن.
if (shapeOnly.length) {
  console.log(`tenant-guard: التريجر شكل على (${shapeOnly.length}): ${shapeOnly.join(", ")}`);
}
if (protectedTables.length) {
  console.log(`tenant-guard: الكتابة مفتوحة ومحمية بالتريجر (${protectedTables.length}): ${protectedTables.join(", ")}`);
}
