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
  return execFileSync("psql", args, {
    encoding: "utf8",
    env: process.env,
  }).trim();
}

function connectionReady() {
  return Boolean(
    process.env.SUPABASE_DB_URL || process.env.PGHOST || process.env.PGDATABASE,
  );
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
  hasExempt = psql(
    "select to_regclass('private.tenant_guard_exempt') is not null",
  );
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
-- التصنيف لكل (جدول × أمر × دور). الدور جزء من الحكم: سياسة على public
-- بتحمي الجميع، وسياسة على service_role بس مش بتحمي العميل.
with roles as (
  select r::text as role from unnest(array['authenticated','anon']) r
   where to_regrole(r::text) is not null
), tbl as (
  select c.oid, c.relname, c.relrowsecurity as rls,
         exists (select 1 from pg_trigger t
                  where t.tgrelid = c.oid and t.tgname = 'trg_tenant_write_guard'
                    and not t.tgisinternal) as has_trigger
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a on a.attrelid = c.oid
   where n.nspname = 'public'
     and c.relkind = 'r'
     and a.attname = 'tenant_id'
     and a.attnum > 0
     and not a.attisdropped
     and not exists (select 1 from private.tenant_guard_exempt e where e.table_name = c.relname)
), cmd as (
  -- truncate مالوش polcmd: RLS مبتغطيهوش أبدًا، فتصنيفه صلاحية بحتة.
  select * from (values ('select','r'),('insert','a'),('update','w'),('delete','d'),('truncate','')) v(cmd, polcmd)
), pol as (
  -- السياسة بتتحسب للدور لو أدوارها فيها public (0) أو الدور نفسه.
  select p.polrelid, p.polpermissive, p.polcmd, p.polroles,
         coalesce(pg_get_expr(p.polqual, p.polrelid),'') || ' ' ||
         coalesce(pg_get_expr(p.polwithcheck, p.polrelid),'') as expr
    from pg_policy p
), m as (
  select t.relname, t.has_trigger, t.rls, k.cmd, r.role,
         has_table_privilege(r.role, t.oid, upper(k.cmd)) as priv,
         exists (select 1 from pol p where p.polrelid = t.oid and p.polpermissive
                  and p.polcmd in (k.polcmd,'*')
                  and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))) as any_perm,
         exists (select 1 from pol p where p.polrelid = t.oid and p.polpermissive
                  and p.polcmd in (k.polcmd,'*')
                  and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))
                  and (p.expr ilike '%tenant_id%'
                    or p.expr ilike '%get_current_tenant%'
                    or p.expr ilike '%is_tenant_member%')) as perm_iso,
         exists (select 1 from pol p where p.polrelid = t.oid and p.polpermissive
                  and p.polcmd in (k.polcmd,'*')
                  and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))
                  and btrim(lower(p.expr)) in ('true','true true')) as perm_true,
         -- كل الـpermissive المتاحة 'false' صريح: منع مقصود، مش منع بالغياب.
         (exists (select 1 from pol p where p.polrelid = t.oid and p.polpermissive
                   and p.polcmd in (k.polcmd,'*')
                   and (0 = any(p.polroles) or r.role::regrole = any(p.polroles)))
          and not exists (select 1 from pol p where p.polrelid = t.oid and p.polpermissive
                   and p.polcmd in (k.polcmd,'*')
                   and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))
                   and btrim(lower(p.expr)) not in ('false'))) as perm_false,
         exists (select 1 from pol p where p.polrelid = t.oid and not p.polpermissive
                  and p.polcmd in (k.polcmd,'*')
                  and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))
                  and (p.expr ilike '%tenant_id%'
                    or p.expr ilike '%get_current_tenant%'
                    or p.expr ilike '%is_tenant_member%')) as restr_iso,
         -- restrictive بتقارن الشركة بالجلسة — مش بس بتذكر الكلمة.
         -- is_platform_admin مش في القايمة (لا هنا ولا في perm_iso): restrictive
         -- بـnot is_platform_admin() بتستثني أدمن، مبتعزلش شركة.
         -- **حدّ معروف:** النمط بيطابق 'tenant_id = (' كمان، فـ'tenant_id =
         -- (select ...)' بتتصنّف عزل قوي وهي مش بالضرورة جلسة. الحالة مش موجودة
         -- على القاعدة النهاردة (كل restrictive بتستخدم get_current_tenant)،
         -- والحد مكتوب مش متصلّح بالظن.
         exists (select 1 from pol p where p.polrelid = t.oid and not p.polpermissive
                  and p.polcmd in (k.polcmd,'*')
                  and (0 = any(p.polroles) or r.role::regrole = any(p.polroles))
                  and (p.expr ilike '%get_current_tenant%'
                    or p.expr ilike '%is_tenant_member%'
                    or p.expr ~* 'tenant_id[[:space:]]*=[[:space:]]*[^''[:space:]]')) as restr_strong
    from tbl t cross join cmd k cross join roles r
)
select relname
       || E'\\t' || cmd
       || E'\\t' || role
       || E'\\t' || (case when has_trigger then 't' else 'f' end)
       || E'\\t' || (case
            when cmd = 'truncate' then case when priv then 'exposed' else 'privilege' end
            when not priv then 'privilege'
            when not rls then 'exposed'
            -- using(true) مفهوم ومفتوح — مش «مش فاهمينه».
            when perm_true and not restr_iso then 'exposed'
            when not any_perm then 'deny_by_default'
            when perm_false then 'deny_by_default'
            -- permissive معزول، أو restrictive بتقارن الشركة بالجلسة — أي واحد كفاية.
            when perm_iso or restr_strong then 'rls_isolation'
            -- restrictive بتذكر الكلمة بس (زي 'tenant_id is not null'): بتطرح
            -- وبتفتح، فمش عزل. بتطلع في التقرير بدل ما تتحسب عزل.
            when restr_iso then 'restrictive_only'
            -- صلاحية مفتوحة، فيه permissive، بس التعبير مش من القايمة المعروفة.
            -- مش «مكشوف» — إحنا مش فاهمينه. الفرق بين تقرير وتخمين.
            else 'unclear_expression'
          end)
  from m
 order by relname, cmd, role`;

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

// أي كائن في public — مش جداول الشركات بس — لسه بيمنح TRUNCATE لدور عميل.
// البوابة كانت بتقيس TRUNCATE على جداول الشركات اللي عليها guard trigger،
// فجدول جديد يعمله دور منشئ تاني (supabase_admin سوبر يوزر، وdefault بتاعه
// لسه بيمنح D) كان ممكن يطلع مفتوح وما يتشافش هنا. الحد معروف، بس الحد
// المعروف اللي بيتكشف غير الحد المعروف اللي بيتنسى.
const PUBLIC_TRUNCATE_SQL = `
select c.relname, c.relkind::text as relkind,
       has_table_privilege('authenticated', c.oid, 'TRUNCATE') as auth,
       has_table_privilege('anon',          c.oid, 'TRUNCATE') as anon
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public'
   and c.relkind in ('r','p','v','m','f')
   and (has_table_privilege('authenticated', c.oid, 'TRUNCATE')
     or has_table_privilege('anon',          c.oid, 'TRUNCATE'))
 order by c.relname`;

const rows = (sql) => {
  const out = psql(sql);
  return out ? out.split("\n").filter(Boolean) : [];
};

const cells = rows(CLASSIFY_SQL).map((line) => {
  const [table, cmd, role, hasTrigger, cls] = line.split("\t");
  return { table, cmd, role, hasTrigger: hasTrigger === "t", cls };
});

const CLASSES = [
  "privilege",
  "deny_by_default",
  "rls_isolation",
  "restrictive_only",
  "unclear_expression",
  "exposed",
];
const SEVERITY = {
  privilege: 0,
  deny_by_default: 0,
  rls_isolation: 0,
  restrictive_only: 1,
  unclear_expression: 1,
  exposed: 2,
};
const RED = new Set(["exposed", "unclear_expression", "restrictive_only"]);
const COMMANDS = ["select", "insert", "update", "delete", "truncate"];

// أسوأ تصنيف بين الأدوار اللي عندها الصلاحية: الخلية محمية لو كل اللي
// يقدر يوصلها محمي.
const byCell = new Map();
for (const c of cells) {
  const key = `${c.table}\u0000${c.cmd}`;
  const prev = byCell.get(key);
  if (!prev || SEVERITY[c.cls] > SEVERITY[prev.cls]) {
    byCell.set(key, {
      table: c.table,
      cmd: c.cmd,
      cls: c.cls,
      hasTrigger: c.hasTrigger,
    });
  }
}
const worst = [...byCell.values()];

const perCommand = Object.fromEntries(
  COMMANDS.map((cmd) => {
    const forCmd = worst.filter((c) => c.cmd === cmd);
    return [
      cmd,
      Object.fromEntries(
        CLASSES.map((k) => [k, forCmd.filter((c) => c.cls === k).length]),
      ),
    ];
  }),
);

const byTable = new Map();
for (const c of worst) {
  if (!byTable.has(c.table))
    byTable.set(c.table, { table: c.table, hasTrigger: c.hasTrigger, bad: [] });
  if (RED.has(c.cls)) byTable.get(c.table).bad.push(`${c.cmd}=${c.cls}`);
}
const tablesWithUncovered = [...byTable.values()]
  .filter((t) => t.bad.length > 0)
  .map((t) => ({ table: t.table, commands: t.bad }));
const tenantTables = byTable.size;
const protectedByTrigger = [...byTable.values()]
  .filter((t) => t.hasTrigger)
  .map((t) => t.table);
const noTruncate = rows(NO_TRUNCATE_SQL);
const publicTruncateOpen = rows(PUBLIC_TRUNCATE_SQL);
const exempt = Number(psql("select count(*) from private.tenant_guard_exempt"));

// service_role معاه bypassrls: مفيش سياسة بتوقفه. بينفصل عن التصنيف دايمًا.
const bypass = rows(
  "select rolname from pg_roles where rolbypassrls and rolname in ('service_role','postgres') order by 1",
);

const report = {
  generated_at: new Date().toISOString(),
  scope:
    "التصنيف لـauthenticated وanon. service_role وpostgres معاهم bypassrls — مش مشمولين ومش محميين بأي سياسة.",
  exposed_note:
    "exposed على الأمر truncate معناه صلاحية تفضية لدور عميل. TRUNCATE مش أمر بيوصل من PostgREST — مفيش مسار HTTP بيفضّي جدول. الخطر في اتصال SQL مباشر أو RPC مستقبلي بالدور ده.",
  tenant_tables: tenantTables,
  commands: perCommand,
  tables_with_uncovered_commands: tablesWithUncovered,
  protected_by_trigger: protectedByTrigger,
  truncate_not_covered: noTruncate,
  truncate_open_in_public: publicTruncateOpen,
  exempt_tables: exempt,
  bypassrls_roles: bypass,
  passed:
    tablesWithUncovered.length === 0 &&
    noTruncate.length === 0 &&
    publicTruncateOpen.length === 0,
};

mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, `${JSON.stringify(report, null, 2)}\n`);

if (!report.passed) {
  if (publicTruncateOpen.length > 0) {
    console.error(
      `tenant-guard: ${publicTruncateOpen.length} كائن في public لسه بيمنح TRUNCATE لدور عميل: ` +
        publicTruncateOpen.map((r) => `${r.relname}(${r.relkind})`).join(", "),
    );
  }
  for (const t of tablesWithUncovered) {
    console.error(`tenant-guard: ${t.table} — ${t.commands.join(" · ")}`);
  }
  if (noTruncate.length) {
    console.error(
      `tenant-guard: حارس الكتابة مش بيغطي TRUNCATE على (${noTruncate.length}): ${noTruncate.join(", ")}`,
    );
  }
  console.error(
    "tenant-guard: exposed = صلاحية مفتوحة وRLS مقفولة. unclear_expression = سياسة موجودة وتعبيرها مش من القايمة المعروفة — راجعها بعينك، مش تخمين.",
  );
  process.exit(1);
}

const summary = COMMANDS.map(
  (cmd) =>
    `${cmd}: ${perCommand[cmd].privilege + perCommand[cmd].deny_by_default + perCommand[cmd].rls_isolation} محمي`,
).join(" · ");

console.log(
  `tenant-guard: OK — ${tenantTables} جدول شركة × ${COMMANDS.length} أوامر (authenticated/anon): ${summary} · ` +
    `${exempt} مستثنى بسبب مكتوب · صفر أمر مكشوف. ` +
    `service_role/postgres معاهم bypassrls — مفيش سياسة بتوقفهم. التقرير: ${OUT}`,
);
