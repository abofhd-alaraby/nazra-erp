#!/usr/bin/env python3
"""يبني حزمة مصالحة الدوال: ميجريشن تقدّمي + rollback، من قرارات مكتوبة.

المدخل: /tmp/reconcile.json (ناتج reconcile_functions.py) + جدول القرارات تحت.
المخرج: ملفات SQL + جدول القرارات markdown.

كل تعريف بيتكتب **بالحرف** من نص `pg_get_functiondef` اللي جمعه الطرفان — مفيش إعادة كتابة.
"""
from _txn import ensure_txn
from _version import assert_unique
import argparse, json, os, re, subprocess, sys

PSQL = "psql"

# القرارات: المفتاح -> (الجهة, السبب)
#   "pub"  = المنشورة هي الحقيقة
#   "main" = main يكسب (استثناء موثّق)
DECISIONS = {
    # البوابة نفسها: main مربوط بالشركة، المنشورة بلا ربط
    "private.can_view_money(text)": ("main", "المنشورة بتتجاوز المدير بلا شرط tenant_id (أي أدمن في أي شركة) — main مربوط بـv_tenant"),
    # مسار صلاحيات: main فيه قايمة 18 قسم ورفض الأقسام المجهولة
    "save_role_section_permissions(uuid,jsonb)": ("main", "main بيرفض الأقسام خارج الـ18 وبيرفض INVALID_CHANGES — المنشورة بتقبل أي مفتاح"),
    # عمليات النسخ الاحتياطي: main أضيق (platform admin)
    "auto_assign_default_tenant()": ("main", "المنشورة بتعمل شركة تلقائيًا عند التسجيل — تغيير دلالة التسجيل مش مصالحة"),
    "handle_new_user()": ("main", "المنشورة بتعمل شركة+عضوية تلقائيًا عند التسجيل — وده بيمنع provision_tenant"),
    "is_tenant_member(uuid,uuid)": ("pub", "المنشورة بتتحقق من الهوية والشركة"),
    "save_invoice_with_items(uuid,jsonb,jsonb)": ("pub", "التحصيل النقدي بيمر على _payment_row_and_journal وعلى فاتورة معتمدة"),
    "prevent_posted_journal_mutation()": ("pub", "المنشورة بترفض تغيير مجاميع القيد المرحّل"),
    "refresh_mv_dashboard_counts()": ("pub", "المنشورة بتضيف 8 حرّاس شركة"),
    "get_current_tenant()": ("pub", "المنشورة بتتحقق من الحساب الموقوف وتحدد الشركة"),
    "backup_health(integer)": ("main", "main بيقصر القراءة على is_platform_admin؛ المنشورة بتسمح لأي أدمن شركة — main أضيق"),
}


# تعديلات معلنة على نص المنشورة، لكل دالة على حدة. مش إعادة كتابة: استبدال حرفي
# لمقطع معروف، ولو المقطع مش موجود التوليد بيفشل (مش بيسكت).
#
# get_dashboard_overview: الغلاف بيفلتر المفاتيح بقايمة سماح صريحة. #96 بيضيف
# مفتاحين للرد: tenant (الشركة اللي اتقرأت) و integrity (علامة سلامة البيانات).
# الاتنين بيانات وصفية مش مبالغ، فلازم يكونوا في القايمة وفي الإسقاط، وإلا
# المستخدم اللي بلا صلاحية مال هيخسر الشركة وعلامة السلامة بعد الدمج.
BODY_PATCHES = {
    "get_dashboard_overview()": [
        ("'current_period_invoices','previous_period_invoices','pending_approvals','error')",
         "'current_period_invoices','previous_period_invoices','pending_approvals','error',\n"
         "                    'tenant','integrity')"),
        ("    'error',                    v_payload->'error'",
         "    'tenant',                   v_payload->'tenant',\n"
         "    'integrity',                v_payload->'integrity',\n"
         "    'error',                    v_payload->'error'"),
    ],
}


def _patch_body(key, body):
    for old, new in BODY_PATCHES.get(key, []):
        if old not in body:
            sys.exit(f"FAIL: مقطع التعديل مش موجود في نص {key} — التوليد متوقف: {old[:60]!r}")
        body = body.replace(old, new, 1)
    return body


ENUM_TYPES = ["payment_method", "document_status", "balance_type", "account_type", "app_role"]


def _qualify(sql):
    """يؤهل أنواع الـenums باسم المخطط — عشان التعريف مايعتمدش على search_path."""
    for e in ENUM_TYPES:
        sql = re.sub(r"::(?!public\.)" + e + r"\b", "::public." + e, sql)
    # نوع من مخطط الإضافات: RETURNS SETOF mv_ar_aging لازم يتأهل باسم مخططه.
    sql = re.sub(r"(?<!extensions\.)\bmv_ar_aging\b", "extensions.mv_ar_aging", sql)
    return sql


def qual_sig(key):
    """توقيع مؤهل بالمخطط بنفس شكل oidvectortypes: public.f(a, b)."""
    name, args = key.split("(", 1)
    args = args.rsplit(")", 1)[0]
    if "." not in name:
        name = "public." + name
    return name + "(" + ", ".join(a.strip() for a in args.split(",") if a.strip()) + ")"


def fingerprint_guard(dsn, sigs, version):
    """حارس بصمة: كل هدف ليه md5 مسجل وقت التوليد، والرجوع يرفض لو اتغير."""
    rows = []
    for sig in sigs:
        q = sig if "." in sig.split("(")[0] else "public." + sig
        out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-d", dsn, "-c",
                              f"select coalesce(md5(pg_get_functiondef('{q}'::regprocedure)),'-')"],
                             capture_output=True, text=True)
        md5 = out.stdout.strip()
        if out.returncode != 0 or not md5 or md5 == "-":
            sys.exit(f"FAIL: مقدرتش أقرا بصمة {sig} من {dsn} — الحارس مش هيتكتب بلا بصمة")
        rows.append((q, md5))
    vals = ",\n    ".join(f"('{s}', '{m}')" for s, m in rows)
    return ["-- حارس البصمة: كل هدف متسجل بmd5 وقت التوليد. لو أي دالة اتغيّرت بعده،",
            "-- الرجوع بيرفض ويطبع البصمتين، بدل ما يستبدل تعريف أحدث بلا ما حد يعرف.",
            "do $fp$", "declare r record; v_now text;", "begin",
            "  for r in select * from (values", "    " + vals,
            "  ) as t(sig, want) loop",
            "    execute format('select md5(pg_get_functiondef(%L::regprocedure))', r.sig) into v_now;",
            "    if v_now is distinct from r.want then",
            f"      raise exception 'rollback {version}: بصمة % اتغيرت — المتوقعة % والموجودة % — الرجوع متوقف', r.sig, r.want, v_now;",
            "    end if;", "  end loop;", "end $fp$;", ""]


def _semi(sql):
    sql = sql.rstrip()
    return sql if sql.endswith(";") else sql + ";"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--reconcile", default="/tmp/reconcile.json")
    ap.add_argument("--outdir", default="supabase/migrations")
    ap.add_argument("--docs", default="docs/reports")
    ap.add_argument("--version", required=True)
    ap.add_argument("--name", default="functions_reconcile_published")
    ap.add_argument("--after-dsn", required=True,
                    help="بناء مطبَّق عليه الميجريشن — منه تتسجل بصمة md5 لكل هدف")
    a = ap.parse_args()
    assert_unique(a.outdir, a.version, a.name)

    rows = json.load(open(a.reconcile, encoding="utf-8"))
    differing = [x for x in rows if x["in_main"] and not x["same"]]
    pub_only = [x for x in rows if not x["in_main"]]

    # ترتيب: اعتماديات البوابة أولًا (_money_impl)، وبعدها الباقي أبجديًا
    def sort_key(x):
        k = x["key"]
        if k.startswith("_money_impl_"):
            return (0, k)
        if k.startswith("private."):
            return (1, k)
        return (2, k)

    defs, reasons = [], []
    for x in sorted(differing, key=sort_key):
        side, why = DECISIONS.get(x["key"], ("pub", None))
        if side == "pub":
            defs.append((x["key"], _qualify(_semi(_patch_body(x["key"], x["pub_def"])))))
        reasons.append((x["key"], side, why or "", "published-only" if not x["in_main"] else ""))

    # الدوال اللي على المنشورة بس — الـ8 اللي البوابة بتعتمد عليهم لازم يدخلوا
    impls = [x for x in pub_only if x["key"].startswith("_money_impl_")]
    for x in sorted(impls, key=lambda z: z["key"]):
        defs.append((x["key"], _qualify(_semi(_patch_body(x["key"], x["pub_def"])))))
        reasons.append((x["key"], "pub", "موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها", "published-only"))

    L = [f"-- {a.version}_{a.name}.sql",
         "-- مصالحة دوال: نقل نسخ المنشورة إلى الريبو كميجريشن تقدّمي (مش رجوع لنسخة أقدم).",
         "-- كل تعريف هنا منقول بالحرف من pg_get_functiondef على المنشورة.",
         f"-- العدد: {len(defs)} دالة.", ""]
    for k, d in defs:
        L += [f"-- ===== {k} =====", d, ""]
    mig = os.path.join(a.outdir, f"{a.version}_{a.name}.sql")
    open(mig, "w", encoding="utf-8").write("\n".join(L))

    # rollback: يرجّع نسخة main للدوال اللي كانت موجودة، ويسقط اللي كانت published-only
    R = [f"-- rollback: {a.version}_{a.name}",
         "-- يرجع نسخة main من كل دالة كانت موجودة، ويسقط اللي اتضافت من المنشورة.",
         "-- الحارس مربوط بأثر التطبيق نفسه وبالتوقيع الكامل، مش بالاسم ومش بسجل نشر خارجي:", "",
         "do $guard$", "begin",
         "  if to_regprocedure('public.get_customer_stats()') is null then",
         f"    raise exception 'rollback {a.version}: أثر الميجريشن مش موجود (الدوال المستوردة مش موجودة) — الرجوع متوقف';",
         "  end if;", "end $guard$;", ""]
    restored = [x["key"] for x in sorted(differing, key=sort_key)
                if DECISIONS.get(x["key"], ("pub", ""))[0] == "pub" and x["main_def"]]
    R += fingerprint_guard(a.after_dsn, restored, a.version)

    for x in sorted(differing, key=sort_key):
        side, _ = DECISIONS.get(x["key"], ("pub", ""))
        if side == "pub" and x["main_def"]:
            # بالحرف: الرجوع بيرجّع نص main كما كان، بلا تأهيل أنواع (التأهيل بيغيّر نص الدالة).
            R += [f"-- إرجاع main: {x['key']}", _semi(x["main_def"]), ""]
    if impls:
        names = ", ".join("'" + qual_sig(x["key"]) + "'" for x in impls)
        R += ["-- إسقاط الـ_money_impl_* اللي الحزمة ضافتها (بالتوقيع الحقيقي من pg_proc، مش من نص المفتاح)",
              "do $drop$", "declare r record;", "begin",
              "  for r in select p.oid::regprocedure as sig from pg_proc p",
              "             join pg_namespace n on n.oid = p.pronamespace",
              "            where n.nspname in ('public','private')",
              f"              and n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' = any (array[{names}]) loop",
              "    execute 'drop function ' || r.sig;",
              "  end loop;", "end $drop$;", ""]
    rb = os.path.join(a.outdir.replace("migrations", "rollbacks"), f"{a.version}_{a.name}_rollback.sql")
    open(rb, "w", encoding="utf-8").write(ensure_txn("\n".join(R)))

    # جدول القرارات
    M = ["# قرارات مصالحة الدوال — مُولَّد", "",
         f"**المولّد:** `scripts/parity/build_reconciliation.py` · **الميجريشن:** `{a.version}_{a.name}.sql` ({len(defs)} دالة)",
         "", "| الدالة | النسخة اللي كسبت | السبب | الاعتماديات |", "|---|---|---|---|"]
    pub_only_names = {x["key"].split("(")[0] for x in pub_only}
    def auto_reason(k):
        x = next((y for y in differing if y["key"] == k), None)
        if not x:
            return "موجودة على المنشورة بس"
        p_, m_ = x["pub_def"], x["main_def"]
        import re as _re
        def n(s, pat):
            return len(_re.findall(pat, s, _re.I))
        if "can_view_money" in p_ or "_money_impl" in p_:
            return "بوابة الفلوس: المنشورة بتحجب المبالغ"
        dp = n(p_, r"\bRAISE\b") - n(m_, r"\bRAISE\b")
        dt = n(p_, r"tenant_id\s*=\s*") - n(m_, r"tenant_id\s*=\s*")
        da = n(p_, r"auth\.uid\(\)") - n(m_, r"auth\.uid\(\)")
        bits = []
        if dp > 0: bits.append(f"+{dp} فحص صريح")
        if dt > 0: bits.append(f"+{dt} حارس شركة")
        if da > 0: bits.append(f"+{da} تحقق هوية")
        if bits:
            return "المنشورة " + " و".join(bits)
        return "فرق شكلي — المنشورة"

    def deps(k):
        body = next((x["pub_def"] for x in differing + pub_only if x["key"] == k), "")
        found = sorted({n for n in pub_only_names if n in body and n != k.split("(")[0]})
        return " · ".join(f"`{n}`" for n in found) or "—"
    for k, side, why, tag in reasons:
        M.append(f"| `{k}` | **{side}** | {why or auto_reason(k)} | {deps(k)} |")
    M += ["", f"**الإجمالي: {len(reasons)} دالة — المنشورة {sum(1 for r in reasons if r[1]=='pub')} · main {sum(1 for r in reasons if r[1]=='main')}.**", ""]
    open(os.path.join(a.docs, "FUNCTION_DECISIONS_branchA.md"), "w", encoding="utf-8").write("\n".join(M))
    print(f"wrote {mig} ({len(defs)} functions) · {rb} · decisions table ({len(reasons)} rows)")


if __name__ == "__main__":
    main()
