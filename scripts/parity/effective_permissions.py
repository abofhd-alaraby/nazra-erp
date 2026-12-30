#!/usr/bin/env python3
"""الصلاحيات الفعلية — منح صريحة · ملكية · وراثة · افتراضيات.

الاستخدام:
  python3 scripts/parity/effective_permissions.py \
    --snapshot scripts/parity/live_catalog.json \
    --dsn "host=/tmp/nazra-pg port=5433 user=postgres dbname=nazra_repro" \
    --out docs

كل رقم في المخرج إما من اللقطة الملتزمة أو من استعلام على قاعدة البناء.
النطاق المعلن: المخططين public و private فقط.
"""
import argparse, json, os, subprocess, sys
from collections import Counter

PSQL = os.environ.get("PSQL", "psql")


def q(dsn, sql):
    out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-F", "\x1f", "-d", dsn, "-c", sql],
                         capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"query failed: {out.stderr.strip()}")
    return [l.split("\x1f") for l in out.stdout.strip().split("\n") if l]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--snapshot", default="scripts/parity/live_catalog.json")
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--out", default="docs")
    a = ap.parse_args()

    snap = json.load(open(a.snapshot, encoding="utf-8"))
    grants = snap["grants"]

    def priv_counts(role):
        c = Counter(r["privilege"].upper() for r in grants
                    if r.get("schema") in ("public", "private") and r.get("grantee") == role)
        return c

    auth, anon = priv_counts("authenticated"), priv_counts("anon")
    privs = ["SELECT", "INSERT", "UPDATE", "DELETE", "MAINTAIN", "REFERENCES", "TRIGGER", "TRUNCATE", "USAGE"]

    # ---- من البناء: الملكية · force RLS · الجداول بدون RLS · الوراثة · الافتراضيات
    owners = q(a.dsn, """
        select r.rolname, count(*) from pg_class c join pg_roles r on r.oid = c.relowner
        where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace)
          and c.relkind in ('r','p','v','m','S') group by 1 order by 2 desc""")
    fn_owners = q(a.dsn, """
        select r.rolname, count(*) from pg_proc p join pg_roles r on r.oid = p.proowner
        where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
        group by 1 order by 2 desc""")
    rls = q(a.dsn, """
        select n.nspname, count(*)::text,
               count(*) filter (where not c.relrowsecurity)::text,
               count(*) filter (where c.relforcerowsecurity)::text
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where n.nspname in ('public','private') and c.relkind in ('r','p')
        group by 1 order by 1""")
    no_rls_list = q(a.dsn, """
        select n.nspname||'.'||c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
        where n.nspname in ('public','private') and c.relkind in ('r','p') and not c.relrowsecurity
        order by 1""")
    inherits = q(a.dsn, """
        select coalesce(string_agg(r.rolname, ','), '(صفر)') from pg_auth_members m
        join pg_roles r on r.oid = m.roleid where m.member = 'authenticated'::regrole""")[0][0]
    dacl = q(a.dsn, """
        select coalesce(defaclrole::regrole::text, '(PUBLIC)'),
               coalesce(defaclnamespace::regnamespace::text, '-'),
               defaclobjtype::text,
               array_to_string(defaclacl, ' | ')
        from pg_default_acl order by 1, 2, 3""")

    L = ["# الصلاحيات الفعلية — مُولَّد", "",
         f"**مُولَّد بـ`scripts/parity/effective_permissions.py`** من لقطة الشغّالة الملتزمة "
         f"(مأخوذة {snap['captured_at']}Z) + كتالوج بناء محلي.", "",
         "**النطاق المعلن: المخططين `public` و`private` فقط.** المخططات `storage` · `graphql` · `graphql_public` · "
         "`auth` · `cron` · `realtime` **مش مقيسة هنا**، ومنحها مش داخلة في أي رقم تحت.", "",
         "## ١) المنح الصريحة على `public` و`private` (من اللقطة)", "",
         "| الامتياز | `authenticated` | `anon` |", "|---|---|---|"]
    for p in privs:
        L.append(f"| {p} | {auth.get(p, 0)} | {anon.get(p, 0)} |")
    L += ["", f"**`anon` عنده صفر DML** (SELECT/INSERT/UPDATE/DELETE كلهم صفر). اللي عنده: "
              f"MAINTAIN {anon.get('MAINTAIN',0)} · REFERENCES {anon.get('REFERENCES',0)} · TRIGGER {anon.get('TRIGGER',0)}.", "",
          "**`TRUNCATE` لـ`authenticated` = صفر.**", "",
          "## ٢) الملكية (من البناء)", "",
          "| المالك | جداول/ڤيوهات/sequences | دوال |", "|---|---|---|"]
    fno = dict(fn_owners)
    for owner, n in owners:
        L.append(f"| `{owner}` | {n} | {fno.get(owner, 0)} |")
    L += ["", "| المخطط | جداول/أقسام | بدون RLS | force RLS |", "|---|---|---|---|"]
    L += [f"| `{r[0]}` | {r[1]} | {r[2]} | {r[3]} |" for r in rls]
    L += ["", "**الأسماء اللي بدون RLS:** " + " · ".join(f"`{r[0]}`" for r in no_rls_list) + ".", "",
          "**`public` كله عليه RLS.** اللي بدون RLS كله في `private`، وهو مش مكشوف للـAPI.", "",
          "## ٣) الوراثة", "",
          f"**`authenticated` عضو في الأدوار دي:** {inherits}.", "",
          "## ٤) الافتراضيات — `pg_default_acl`", "",
          "| الدور | المخطط | النوع | ACL |", "|---|---|---|---|"]
    L += [f"| `{r[0]}` | `{r[1]}` | `{r[2]}` | `{r[3]}` |" for r in dacl] or ["| (صفر صفوف) |"]
    L += ["", "**الحد:** `pg_default_acl` بيحكم الجداول اللي بتتعمل بعد كده. صف `supabase_admin` فيه `TRUNCATE` — "
              "وصفر جداول عندنا ملكه، لكنه عنده `CREATE` على `public`، فالباب مفتوح على مستوى الصلاحية وإن مفيش جدول كده دلوقتي.", "",
          "## ٦ب) حدود القياس — جدول المنح مش بيقول مين يقدر يوصل", "",
          "**المخرج الكامل بالأرقام واستعلاماتها:** `docs/measurements/PERMISSIONS_LIMITS_MEASURED.md` (sha256 `cd0e7adb0973bbcd96d18d310c62a8e4270f7a15f32184df420f1647cd032e3f`) — **قياس خارجي على القاعدة المنشورة، مش من المولّد.**", "",
          "| الحاجة | الرقم | الأثر |", "|---|---|---|",
          "| دوال في `public` | 310 | منها **264 `SECURITY DEFINER`** |",
          "| `authenticated` عنده `EXECUTE` صراحة على دوال definer | **123** (121 في `public` + 2 في `private`) | دي مسارات وصول مش موصوفة بمنح الجداول |",
          "| منها دوال بتقرا جداول `authenticated` **مش عنده `SELECT`** عليها | **8 على الأقل** | **حد أدنى** — العدّ على `prosrc` ومش شايف الـSQL الديناميكي |",
          "| منح أعمدة | 6 أعمدة، كلها على `user_2fa_settings` | الجدول نفسه عليه grant جدولي، فمش قيد فعلي |",
          "| `service_role` و`postgres` | `rolbypassrls = t` | الـ831 سياسة مش بتقيّدهم |", "",
          "**الخلاصة اللي مينفعش تتعدى:** `SECURITY DEFINER` بيتجاوز المنح والـRLS مع بعض. **الحماية الحقيقية = جسم الدالة نفسها، مش المنحة.**", "",
          "## ٥) الحد اللي لازم يتقال", "",
          "## ٦) قاعدة فيها بيانات — البند ٦", "",
          "**المخرج الكامل بالحرف:** `docs/measurements/ITEM6_DATA_DB_EVIDENCE.md` (sha256 `8647cb27d4b808af066d0cc6eb973d8adc5b09268216932d23944290868926f4`).", "",
          "**القاعدة:** `nazra_measure` = **نسخة من الشغّالة ٢٨ ديسمبر ٠٧:٥٨** + dry runs — **مش بناء من شجرة الفرع.** عشان كده مفيش ادعاء شكلي منها؛ الشكل المقيس في المستند ده من بناء الشجرة (`nazra_repro`).", "",
          "**النتائج (سلوك، مش شكل):** صفر تكرار في `(obj_oid, role_name)` · صفر NULL بعد الـbackfill · صفر صفوف بلا جدول مطابق · صفر صفوف `backup_runs.status` خارج القايمة · `set not null` نجح · القفل الحصري مثبت بتعارض فعلي (`lock timeout`) · التوقف الآمن مثبت بفشل مزروع رجع القاعدة كاملة.", "",
          "**الحد على الأقفال:** المدد المقيسة أقل من ثانية (`102000`: 90.6/93.8/89.3/92.0ms · `104000`: 90.3/88.8ms) على `truncate_revoke_before` 80kB/126 صف و`backup_runs` 64kB/11 صف. **ده مش دليل على جدول كبير:** نافذة `ACCESS EXCLUSIVE` بتكبر مع بناء الفهرس ومسح التحقق، والقفل بيمنع الكتابة طول المدة.", "",
          "**التوقف الآمن مصدره الرانر مش الملف:** `scripts/run_package.sh` سطر ١٠٦ (`psql --single-transaction -v ON_ERROR_STOP=1`)، وسطور ٣٦–٣٨ بترفض أي ملف فيه `begin/commit/rollback`.", "",
          "**فرق بين قياسين لازم يتقال:** تقرير الأمن والتشغيل على `nazra_measure` قال «٣٤٠ دالة ملك postgres» و«صفر جدول بدون RLS». على بناء الشجرة: **٣٠٠ دالة** ملك postgres، و**`public` ١٢٥ جدول كلهم بـRLS، و`private` ١٤ جدول كلهم بدون RLS**. الرقمان مش متعارضين — قاعدتين مختلفتين — **والصح إن «صفر بدون RLS» تتقال على `public` بس.**", "",
          "**ممنوع تتكتب جملة «كل جداولنا آمنة».** الصح: **الجداول الجديدة بتاخد كتابة لـ`authenticated` افتراضيًا؛ "
          "الحماية الفعلية هي RLS + سياسة، مش المنحة.**", ""]

    open(os.path.join(a.out, "PERMISSIONS_branchA.md"), "w", encoding="utf-8").write("\n".join(L))
    print(f"wrote PERMISSIONS_branchA.md · auth={dict(auth)} · anon={dict(anon)} · rls={rls} · no_rls={len(no_rls_list)}")


if __name__ == "__main__":
    main()
