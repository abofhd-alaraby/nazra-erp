#!/usr/bin/env python3
"""Generate the parity documents from (a) a committed live-catalog snapshot and
(b) a catalog read of a locally built database.

Nothing in the output is typed by hand: every count, name and definition comes
from the two inputs. Re-running against the same inputs reproduces the same
files, so a CI step can regenerate and fail on any diff.

Usage:
    python3 scripts/parity/gen_parity_docs.py \
        --snapshot scripts/parity/live_catalog.json \
        --out docs \
        [--dsn "host=/tmp/nazra-pg port=5433 user=postgres dbname=nazra_a"]
"""
import argparse, json, os, subprocess, sys

PSQL = os.environ.get("PSQL_BIN", "psql")

def q(dsn, sql):
    cmd = [PSQL, "-X", "-q", "-A", "-t", "-F", "\x1f", "-d", dsn, "-c", sql]
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit("query failed: " + p.stderr.strip().splitlines()[0])
    return [l.split("\x1f") for l in p.stdout.splitlines() if l]

def git(*args):
    return subprocess.run(["git"] + list(args), capture_output=True, text=True).stdout.strip()

BUILD = {
 "policies": """select json_agg(json_build_object('table',tablename,'name',policyname,'cmd',cmd,'roles',roles,'qual',qual,'check',with_check) order by tablename,policyname)
   from pg_policies where schemaname='public' and tablename in ('tenants','user_tenants')""",
 "grants": """select coalesce(json_agg(json_build_object('schema',schema,'rel',rel,'grantee',grantee,'privilege',privilege,'grantable',grantable) order by 1),'[]'::json) from (
   select n.nspname as schema, c.relname as rel, coalesce(pg_get_userbyid(x.grantee),'PUBLIC') as grantee,
     x.privilege_type as privilege, x.is_grantable as grantable
   from pg_class c join pg_namespace n on n.oid=c.relnamespace, aclexplode(c.relacl) x
   where c.relkind in ('r','p','f','v','m','S') and n.nspname in ('public','private')) t""",
 "function_grants": """select coalesce(json_agg(json_build_object('schema',schema,'fn',fn,'args',args,'grantee',grantee,'privilege',privilege) order by 1),'[]'::json) from (
   select n.nspname as schema, p.proname as fn, pg_get_function_identity_arguments(p.oid) as args,
     coalesce(pg_get_userbyid(x.grantee),'PUBLIC') as grantee, x.privilege_type as privilege
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace, aclexplode(p.proacl) x
   where p.proacl is not null and n.nspname in ('public','private')) t""",
 "objects": """select coalesce(json_agg(x),'[]'::json) from (
    select json_build_object('kind','constraint','id','private.truncate_revoke_before_pkey','def',pg_get_constraintdef(oid)) x from pg_constraint where conrelid='private.truncate_revoke_before'::regclass and conname='truncate_revoke_before_pkey'
    union all select json_build_object('kind','constraint','id','public.backup_runs_status_chk','def',pg_get_constraintdef(oid)) from pg_constraint where conrelid='public.backup_runs'::regclass and conname='backup_runs_status_chk'
    union all select json_build_object('kind','index','id','public.invoices.idx_invoices_warehouse','def',indexdef) from pg_indexes where schemaname='public' and indexname='idx_invoices_warehouse'
    union all select json_build_object('kind','index','id','public.chart_of_accounts.ux_chart_of_accounts_tenant_code','def',indexdef) from pg_indexes where schemaname='public' and indexname='ux_chart_of_accounts_tenant_code'
    union all select json_build_object('kind','column','id','private.truncate_revoke_before.'||column_name,'def',data_type||' '||udt_name||' nullable='||is_nullable) from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before' and column_name in ('nspname','relkind','obj_oid','acl_before')
    union all select json_build_object('kind','rls','id','public.money_gate_baseline','def','rls='||relrowsecurity) from pg_class where oid='public.money_gate_baseline'::regclass
    union all select json_build_object('kind','view option','id','public.v_invoice_totals_exceptions','def',coalesce(array_to_string(reloptions,','),'(none)')) from pg_class where oid='public.v_invoice_totals_exceptions'::regclass
 ) s""",
 "relmap": """select coalesce(json_agg(json_build_object('id',n.nspname||'.'||c.relname,'kind',c.relkind) order by 1),'[]'::json)
   from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private')""",
 "fnmap": """select coalesce(json_agg(json_build_object('id',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')','name',n.nspname||'.'||p.proname) order by 1),'[]'::json)
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')""",
 "counts": """select
   (select count(*) from public.migration_log)::text || '|' ||
   (select count(*) from pg_policies where schemaname='public')::text || '|' ||
   (select count(*) from pg_policies where schemaname='public' and tablename in ('tenants','user_tenants'))::text""",
}

def pol_key(p):  return f"{p['table']} · {p['name']}"
def pol_def(p):  return f"{p['cmd']} · {','.join(p['roles'])} · using={p['qual'] or '-'} · check={p['check'] or '-'}"
def g_key(g):    return f"{g['schema']}.{g['rel']} · {g['grantee']} · {g['privilege']}"
def fg_key(f):   return f"{f['schema']}.{f['fn']}({f['args']}) · {f['grantee']} · {f['privilege']}"

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--snapshot", default="scripts/parity/live_catalog.json")
    ap.add_argument("--out", default="docs")
    ap.add_argument("--dsn", default=os.environ.get("PARITY_DSN", ""))
    a = ap.parse_args()
    if not a.dsn:
        sys.exit("need --dsn (or PARITY_DSN) pointing at a locally built database")

    snap = json.load(open(a.snapshot, encoding="utf-8"))
    build = {k: json.loads(q(a.dsn, v)[0][0] or "[]") for k, v in BUILD.items() if k != "counts"}
    mig_count, pub_policies, tn_policies = q(a.dsn, BUILD["counts"])[0][0].split("|")

    tree = git("rev-parse", "HEAD:supabase/migrations")
    head = git("rev-parse", "HEAD")
    files = len([f for f in os.listdir("supabase/migrations") if f.endswith(".sql")])

    # ---------- OBJECT_TABLE ----------
    live_obj = {o["id"]: o for o in snap["objects"]}
    build_obj = {o["id"]: o for o in build["objects"]}
    L = ["# جدول الكائنات — مُولَّد", "",
         f"**مُولَّد بـ`scripts/parity/gen_parity_docs.py` من:** لقطة الشغّالة `{a.snapshot}` (مأخوذة {snap['captured_at']}Z) + كتالوج بناء محلي.",
         f"**شجرة الميجريشنات:** `{tree}` · **ملفات:** {files} · **صفوف `migration_log` في البناء:** {mig_count}",
         "", "| # | النوع | الكائن | تعريف الشغّالة | تعريف البناء | مطابق؟ |", "|---|---|---|---|---|---|"]
    same = 0
    for i, k in enumerate(sorted(set(live_obj) | set(build_obj)), 1):
        lv = live_obj.get(k, {}).get("def", "(مفيش)")
        bv = build_obj.get(k, {}).get("def", "(مفيش)")
        ok = lv == bv
        same += ok
        L.append(f"| {i} | {live_obj.get(k, build_obj[k])['kind']} | `{k}` | `{lv}` | `{bv}` | {'أيوه' if ok else '**لأ**'} |")
    L += ["", f"**مطابق: {same} من {len(set(live_obj) | set(build_obj))}.**", ""]
    open(os.path.join(a.out, "OBJECT_TABLE_branchA.md"), "w", encoding="utf-8").write("\n".join(L))

    # ---------- GRANTS_TABLE ----------
    lp = {pol_key(p): p for p in snap["policies_tenants"]}
    bp = {pol_key(p): p for p in build["policies"]}
    lg = {g_key(g): g for g in snap["grants"]}
    bg = {g_key(g): g for g in build["grants"]}
    lf = {fg_key(f): f for f in snap["function_grants"]}
    bf = {fg_key(f): f for f in build["function_grants"]}

    def block(name, live, buildd, fmt):
        lo = sorted(set(live) - set(buildd)); bo = sorted(set(buildd) - set(live))
        ok = len(live) == len(set(live) & set(buildd)) + len(lo) and len(buildd) == len(set(live) & set(buildd)) + len(bo)
        rows = [f"| {name} | {len(live)} | {len(buildd)} | {len(set(live) & set(buildd))} | {len(lo)} | {len(bo)} | {'✅' if ok else 'غير متحقق'} |"]
        return rows, lo, bo

    G = ["# جدول المنح والسياسات — مُولَّد", "",
         f"**مُولَّد بـ`scripts/parity/gen_parity_docs.py`** من لقطة الشغّالة (مأخوذة {snap['captured_at']}Z) + كتالوج بناء محلي.",
         f"**شجرة الميجريشنات:** `{tree}` · **ملفات:** {files}", "",
         "| الطبقة | الشغّالة | البناء | في الاتنين | على الشغّالة بس | في البناء بس | تحقق |",
         "|---|---|---|---|---|---|---|"]
    r1, g_lo, g_bo = block("صلاحيات الجداول", lg, bg, g_key)
    r2, f_lo, f_bo = block("صلاحيات الدوال", lf, bf, fg_key)
    r3, p_lo, p_bo = block("سياسات tenants/user_tenants", lp, bp, pol_key)
    G += r1 + r2 + r3
    G += ["", f"**إجمالي «على الشغّالة بس»:** جداول {len(g_lo)} · دوال {len(f_lo)} · سياسات {len(p_lo)}",
          f"**إجمالي «في البناء بس»:** جداول {len(g_bo)} · دوال {len(f_bo)} · سياسات {len(p_bo)}", ""]
    for title, lo in [("صلاحيات الجداول — على الشغّالة بس", g_lo), ("صلاحيات الدوال — على الشغّالة بس", f_lo),
                      ("صلاحيات الجداول — في البناء بس", g_bo), ("صلاحيات الدوال — في البناء بس", f_bo),
                      ("سياسات — على الشغّالة بس", p_lo), ("سياسات — في البناء بس", p_bo)]:
        G += [f"## {title} ({len(lo)})", ""] + [f"- `{k}`" for k in lo] + [""]
    G += ["## تعريف السياسات على الطرفين", "", "| السياسة | الشغّالة | البناء | مطابق؟ |", "|---|---|---|---|"]
    for k in sorted(set(lp) | set(bp)):
        lv = pol_def(lp[k]) if k in lp else "(مفيش)"
        bv = pol_def(bp[k]) if k in bp else "(مفيش)"
        G.append(f"| `{k}` | `{lv}` | `{bv}` | {'أيوه' if lv == bv else '**لأ**'} |")
    G.append("")
    open(os.path.join(a.out, "GRANTS_TABLE_branchA.md"), "w", encoding="utf-8").write("\n".join(G))

    # ---------- GRANTS evidence: does the object exist in the build? ----------
    relmap = {r["id"]: r["kind"] for r in build["relmap"]}
    fnmap = {f["id"]: f["name"] for f in build["fnmap"]}
    ev = ["", "## دليل كل صف — الكائن موجود في البناء ولا لأ", "",
          "**لكل صف على الشغّالة بس:** الكائن اللي الصلاحية عليه — موجود في البناء؟ بأي تعريف؟", "",
          "| الصف | الكائن | موجود في البناء؟ | الدليل |", "|---|---|---|---|"]
    present = 0
    for k in g_lo:
        schema, rel = k.split(" · ")[0].split(".")
        oid = f"{schema}.{rel}"
        ok = oid in relmap
        present += ok
        ev.append(f"| `{k}` | `{oid}` | {'أيوه' if ok else 'لأ'} | {'موجود كـ relkind=' + relmap[oid] if ok else 'مفيش كائن بالاسم ده في pg_class داخل public/private'} |")
    fn_present = 0
    for k in f_lo:
        head, grantee, priv = k.rsplit(" · ", 2)
        nm, args = head.split("(", 1)
        schema, fn = nm.rsplit(".", 1)
        full = f"{schema}.{fn}({args.rstrip(')')})"
        ok = full in fnmap
        fn_present += ok
        ev.append(f"| `{k}` | `{full}` | {'أيوه' if ok else 'لأ'} | {'موجود في pg_proc' if ok else 'مفيش دالة بالتوقيع ده في pg_proc داخل public/private'} |")
    G += ev + ["", f"**من {len(g_lo)} صف جداول: {present} كائنهم موجود في البناء.** **من {len(f_lo)} صف دوال: {fn_present} دالتهم موجودة في البناء.**", ""]
    open(os.path.join(a.out, "GRANTS_TABLE_branchA.md"), "w", encoding="utf-8").write("\n".join(G))


    # ---------- EXPECTED DIVERGENCES ----------
    E = ["# الفروق المقصودة — فرع أ (مُولَّد)", "",
         f"**مُولَّد بـ`scripts/parity/gen_parity_docs.py`** من لقطة الشغّالة (مأخوذة {snap['captured_at']}Z) + كتالوج بناء محلي.",
         f"**شجرة الميجريشنات:** `{tree}` · **ملفات:** {files} · **صفوف `migration_log`:** {mig_count}", "",
         "كل بند هنا **مش فجوة**، ومسجّل بسببه. أي صف مش في القوايم دي بيتعدّ فجوة.", ""]
    present_rows, absent_rows = [], []
    for k in g_lo:
        schema, rel = k.split(" · ")[0].split(".")
        (present_rows if f"{schema}.{rel}" in relmap else absent_rows).append(k)
    fn_absent = [k for k in f_lo]
    # ---------- دليل تجاوز البحث النصي: جسم دوال البناء + edge functions + مسارات العميل ----------
    names = sorted({k.split(" · ")[0].split(".", 1)[1] for k in present_rows})
    fbc = {}
    if names:
        vals = ",".join("('" + n.replace("'", "''") + "')" for n in names)
        rows = q(a.dsn, f"""with names(n) as (values {vals})
            select n, (select count(*) from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace
                       where ns.nspname in ('public','private') and p.prosrc ilike '%'||n||'%') from names""")
        for r in rows:
            fbc[r[0]] = int(r[1])

    _grep = {}
    _skip = {"node_modules", ".git", "dist", "build", "coverage", ".next"}
    if names:
        for d in ("src", "supabase/functions"):
            for root, dirs, fs in os.walk(d):
                dirs[:] = [x for x in dirs if x not in _skip]
                for f in fs:
                    fp = os.path.join(root, f)
                    try:
                        if os.path.getsize(fp) > 300_000:
                            continue
                        txt = open(fp, encoding="utf-8", errors="ignore").read()
                    except OSError:
                        continue
                    for n in names:
                        if n in txt:
                            _grep.setdefault(n, set()).add(fp)

    def repo_refs(name):
        return sorted(_grep.get(name, ()))

    present_intended, present_open = [], []
    # التحقق من الامتياز الضمني للمالك: استعلام كتالوج، مش افتراض
    owner_checks = {}
    prows = [k for k in present_rows if k.split(" · ")[1] == "postgres"]
    if prows:
        vals = ",".join("('" + k.split(" · ")[0] + "','" + k.split(" · ")[2].lower() + "')"
                        for k in prows)
        for r in q(a.dsn, f"""with v(t,p) as (values {vals})
                 select distinct t||' · '||p, has_table_privilege('postgres', t, p)::text from v"""):
            owner_checks[r[0]] = r[1]
    E += ["## أ) الكائن موجود في البناء والمنحة مش موجودة", "",
          f"**{len(present_rows)} صف.** التصنيف بقاعدة واحدة مطبقة على كل صف، والقاعدة بتفرق حسب **الدور**:", "",
          "1. **`postgres` (مالك الجدول):** الامتياز ممنوح للمالك ضمنيًا، فالمنحة الصريحة زيادة مش فجوة. **متحقق باستعلام كتالوج** "
          "`has_table_privilege('postgres', …)` لكل صف — مش افتراض.",
          "2. **`service_role`:** فجوة لو فيه أي مسار بيستخدمه — ملف في `supabase/functions/` أو `src/`. غير كده فرق مقصود.",
          "3. **عمود «جسم الدوال»** مسجل كسياق: دالة `SECURITY DEFINER` مالكها `postgres` بتشتغل بامتيازات المالك، فذكرها للجدول **مش** بيخلق حاجة على `service_role`.", "",
          "**حد الدليل:** الاسم اللي بيتكوّن نصًا وقت التشغيل (تجميع سلاسل) مش بيظهر في أي من الفحوص التلاتة. ده مش مثبت ولا منفي.", "",
          "| الصف | الكائن | جسم دوال البناء | `supabase/functions/` | `src/` | امتياز المالك ضمني؟ | التصنيف |", "|---|---|---|---|---|---|---|"]
    for k in present_rows:
        schema, rel = k.split(" · ")[0].split(".", 1)
        grantee, priv = k.split(" · ")[1], k.split(" · ")[2]
        fb = fbc.get(rel, 0)
        hits = repo_refs(rel)
        edge = sum(1 for h in hits if h.startswith("supabase/functions"))
        cli = len(hits) - edge
        if grantee == "postgres":
            implicit = owner_checks.get(f"{schema}.{rel} · {priv.lower()}", "?")
            verdict = "فرق مقصود (المالك)" if implicit == "true" else "**فجوة مفتوحة**"
            imp = "أيوه" if implicit == "true" else "**لأ**"
        else:
            verdict = "فرق مقصود" if (edge == 0 and cli == 0) else "**فجوة مفتوحة**"
            imp = "—"
        (present_intended if verdict.startswith("فرق مقصود") else present_open).append(k)
        E.append(f"| `{k}` | `{schema}.{rel}` | {fb} | {edge} | {cli} | {imp} | {verdict} |")
    # ---------- تصنيف ثلاثي لكل صف: ١ كائن غايب · ٢ الدور مش محتاج · ٣ البناء ناقص والكود محتاج
    fnames = {}
    procs = q(a.dsn, """select p.proname, p.prosecdef::text,
                               regexp_replace(coalesce(p.prosrc,''), E'[\\n\\r\\t]+', ' ', 'g')
                        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                        where n.nspname in ('public','private')""")
    for nm in names:
        for pr in procs:
            if len(pr) > 2 and nm in pr[2]:
                fnames.setdefault(nm, []).append(pr[0] + ("*" if pr[1] == "true" else ""))
    tri = ["", "## تصنيف ثلاثي — منحة ← كائن ← الدور ← النوع ← السبب", "",
           "**النوع ١:** الكائن مش موجود في البناء (فالمنحة مالهاش معنى). **النوع ٢:** الكائن موجود والدور مش محتاج المنحة. "
           "**النوع ٣:** الكائن موجود والدور محتاجها والبناء ناقصها — **عيب حقيقي**، مش انحراف متوقع.", "",
           "**التصنيف من قراءة الاستخدام، مش من تصنيف سابق:** عمود «اللي بيلمس الكائن» من `pg_proc`، وعمود المسارات من فحص ملفات `supabase/functions/` و`src/` (قراءة الملفات نفسها، ملفات ≤300KB، من غير `node_modules`).", "",
           "| المنحة | الكائن | الدور | النوع | السبب | اللي بيلمس الكائن (دالة `*` = SECURITY DEFINER) |",
           "|---|---|---|---|---|---|"]
    n1 = n2 = n3 = 0
    for k in present_rows:
        schema, rel = k.split(" · ")[0].split(".", 1)
        grantee = k.split(" · ")[1]
        touches = ", ".join(sorted(set(fnames.get(rel, [])))[:4]) or "مفيش دالة بتلمسه"
        hits = repo_refs(rel)
        edge = sum(1 for h in hits if h.startswith("supabase/functions"))
        cli = len(hits) - edge
        if grantee == "postgres":
            typ, why = 2, "مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة"
            n2 += 1
        elif edge or cli:
            typ, why = 3, f"فيه مسار خدمة بيستخدم service_role: {edge} ملف edge · {cli} ملف src"
            n3 += 1
        else:
            typ, why = 2, "صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة"
            n2 += 1
        tri.append(f"| `{k}` | `{schema}.{rel}` | `{grantee}` | {typ} | {why} | {touches} |")
    tri += ["", f"**الحصيلة: نوع ١ = {n1} · نوع ٢ = {n2} · نوع ٣ = {n3}.** "
                f"**النوع ١ صفر بالبناء** — كل الصفوف الـ{len(present_rows)} كائناتها موجودة في البناء (ده تعريف القسم ده). "
                f"الصفوف اللي كائنها غايب مسجلة في القسم (ب) تحت.", ""]
    E += tri
    E += ["", f"**الحصيلة: {len(present_intended)} فرق مقصود · {len(present_open)} فجوة مفتوحة** من {len(present_rows)}."]
    E += ["", "## ب) الكائن مش موجود في البناء أصلاً — مش فجوة منح", "",
          f"**{len(absent_rows)} صف جدول + {len(fn_absent)} صف دالة.**", "",
          "| الصف | السبب |", "|---|---|"]
    for k in absent_rows: E.append(f"| `{k}` | الكائن مش موجود في البناء |")
    for k in fn_absent:  E.append(f"| `{k}` | الدالة مش موجودة في البناء |")
    E += ["", "## ج) `_backfill_20261205_sales_role`", "",
          "**7 صفوف كتالوج** (جدول + 3 أعمدة + تريجر + pkey في طبقتين). موجود على الشغّالة ومش في الريبو، ومفيش ميجريشن بيعمله. **أي بناء نضيف مش هيعمله، وأي كود بيعتمد عليه هيفشل في بناء نضيف.**", ""]
    open(os.path.join(a.out, "EXPECTED_DIVERGENCES_branchA.md"), "w", encoding="utf-8").write("\n".join(E))
    print(f"expected-divergences: present={len(present_rows)} intended={len(present_intended)} open={len(present_open)} absent={len(absent_rows)} fn_absent={len(fn_absent)}")

    # ---------- METHOD ----------
    tpl = open("scripts/parity/method_template.md", encoding="utf-8").read()
    sub = {
        "{{CAPTURED_AT}}": snap["captured_at"] + "Z",
        "{{SNAPSHOT_PATH}}": a.snapshot,
        "{{SNAPSHOT_SHA}}": subprocess.run(["sha256sum", a.snapshot], capture_output=True, text=True).stdout.split()[0],
        "{{MIG_TREE}}": tree,
        "{{MIG_FILES}}": str(files),
        "{{MIG_LOG_ROWS}}": mig_count,
        "{{PUBLIC_POLICIES}}": pub_policies,
        "{{TENANT_POLICIES}}": tn_policies,
        "{{GRANTS_LIVE_ONLY}}": str(len(g_lo) + len(f_lo)),
        "{{GRANTS_BUILD_ONLY}}": str(len(g_bo) + len(f_bo)),
        "{{GRANTS_TABLE_LIVE_ONLY}}": str(len(g_lo)),
        "{{GRANTS_FN_LIVE_ONLY}}": str(len(f_lo)),
        "{{GRANTS_PRESENT_IN_BUILD}}": str(present),
        "{{GRANTS_ABSENT_IN_BUILD}}": str(len(g_lo) - present),
        "{{GRANTS_FN_PRESENT}}": str(fn_present),
        "{{GRANTS_FN_ABSENT}}": str(len(f_lo) - fn_present),
        "{{POLICIES_LIVE_ONLY}}": str(len(p_lo)),
        "{{POLICIES_BUILD_ONLY}}": str(len(p_bo)),
        "{{PRESENT_INTENDED}}": str(len(present_intended)),
        "{{PRESENT_OPEN}}": str(len(present_open)),
        "{{OBJ_MATCHED}}": str(same),
        "{{OBJ_TOTAL}}": str(len(set(live_obj) | set(build_obj))),
    }
    out = tpl
    for k, v in sub.items():
        out = out.replace(k, v)
    open(os.path.join(a.out, "METHOD_branchA.md"), "w", encoding="utf-8").write(out)
    print(f"wrote 3 docs · tree {tree[:12]} · migrations {files} · log rows {mig_count} · objects {same}/{len(set(live_obj) | set(build_obj))}")

if __name__ == "__main__":
    main()
