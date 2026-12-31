#!/usr/bin/env python3
"""توليد جسم `_money_impl_*` من **أحدث تعريف مباشر** في الشجرة، بدل الحالة المتجمّدة يوم الـRENAME.

المشكلة اللي بيحلها: `20261216151000` بيحوّل دوال المال لـ`_money_impl_*` بالـRENAME.
أي تعديل بعد كده على الدالة المباشرة (زي `20261228182000` لعدّادات عروض الأسعار) بيروح
على الدالة المباشرة، والجسم المولّد بيفضل على حالة يوم التحويل. الغلاف بيرجّع الجسم القديم.

المدخلات:
  --source-dsn   بناء من الشجرة **بلا** حزم المصالحة (main + أي PR أحدث دخل).
                 منه بيُقرأ التعريف المباشر الأحدث لكل دالة.
  --current-dsn  بناء **بحزم المصالحة**. منه تُقرأ أجسام `_money_impl_*` الحالية (للـrollback).
  --version      رقم الترحيل. لازم يكون أعلى من أي ترحيل بيغيّر نفس الدوال.

المخرج: ميجريشن + rollback. الملفان بيتكتبوا بعد نجاح كل الفحوص فقط (مفيش مخرج جزئي).
"""
from _txn import ensure_txn
from _version import assert_unique, valid_stamp
import argparse, datetime, os, re, subprocess, sys, tempfile

PSQL = "psql"

DEFAULT_FUNCS = [
    "get_unpaid_invoices_summary()",
    "get_dashboard_overview()",
    "get_customer_statement(uuid, date, date)",
    "get_customer_financial_summary(uuid)",
    "get_customer_aging(uuid)",
    "get_customer_health_score(uuid)",
    "get_customer_chart_data(uuid)",
    "get_monthly_sales_decline()",
]


def next_version(outdir, min_version="20261231130000"):
    """أعلى رقم موجود في المجلد + ساعة. بيتحسب من الشجرة نفسها، مش رقم مكتوب بإيد.

    ليه ساعة: كل الملفات بتقف على حدود الدقايق، و+ساعة بتضمن الترتيب بعد أي ملف
    ممكن ينزل قبلنا (زي 20261231016000)، ومعالجة اليوم بتتم بالتقويم مش بالجمع.
    """
    names = [os.path.basename(f) for f in os.listdir(outdir) if re.match(r"^\d{14}_", os.path.basename(f))]
    # أسماء قديمة بأرقام مش توقيت (زي 20261204076000) بتتخطى في حساب الأعلى،
    # لكن الرقم اللي بيتولّد لازم يكون توقيتًا صالحًا — assert_unique بيرفض غيره.
    pref = [int(n[:14]) for n in names if valid_stamp(n[:14])]
    if not pref:
        sys.exit("FAIL: مفيش ملفات ميجريشن في المجلد — مفيش مرجع للرقم")
    mx = max(pref)
    dt = datetime.datetime.strptime(str(mx), "%Y%m%d%H%M%S") + datetime.timedelta(hours=1)
    if dt.hour == 0 and dt.minute == 0:
        dt = dt  # بعد منتصف الليل: الرقم صالح زي ما هو
    out = dt.strftime("%Y%m%d%H%M%S")
    if out < min_version:
        # الأرضية بتغلب: شجرتي مافيهاش الفروع التانية، فأعلى رقم عندي مش دليل تفرّد.
        out = min_version
    if out <= str(mx):
        sys.exit("FAIL: الرقم المحسوب مش أعلى من أعلى رقم في الشجرة")
    return out


# تعديلات معلنة على الجسم المولّد، لكل دالة. استبدال حرفي، ولو المقطع مش موجود
# التوليد بيفشل. count=0 يعني كل التكرارات.
#
# get_dashboard_overview: عدّاد عروض الأسعار.
# التصحيح المقيس (٣١ ديسمبر): الجدولين **الاتنين بياخدوا كتابات**:
#   quotations ← legacyQuotationsRepository.create (QuotationFormDialog في /quotations)
#   quotes     ← save_quotation_with_items (useQuotes في /quotes)
# فقراءة جدول واحد بتغلط على مستخدمي الشاشة التانية. العدّاد بيجمع الاتنين بنطاق الشركة.
BODY_PATCHES = {
    # مفيش تعديلات على الجسم دلوقتي. العدّاد بيفضل على quotes زي أحدث تعريف في الشجرة،
    # لأن /quotations بيريدايركت لـ/quotes ودي بتقرا quotes (routes/_app/quotations/index.tsx).
}


def _patch_body(key, body):
    for old, new, cnt in BODY_PATCHES.get(key, []):
        if old not in body:
            sys.exit(f"FAIL: مقطع التعديل مش موجود في {key}: {old[:70]!r}")
        body = body.replace(old, new) if cnt == 0 else body.replace(old, new, cnt)
    return body


def q(dsn, sql):
    out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-d", dsn, "-c", sql],
                         capture_output=True, text=True)
    if out.returncode != 0:
        print(out.stderr, file=sys.stderr)
        sys.exit(1)
    return out.stdout


def fn_name(sig):
    return sig.split("(")[0]


def defof(dsn, sig):
    txt = q(dsn, f"select pg_get_functiondef('public.{sig}'::regprocedure)").strip()
    return txt or None


def rename_to_impl(body, sig):
    name = fn_name(sig)
    impl = "_money_impl_" + name
    # أول سطر: CREATE OR REPLACE FUNCTION public.<name>(
    pat = re.compile(r"(CREATE OR REPLACE FUNCTION\s+)public\." + re.escape(name) + r"(\s*\()")
    if not pat.search(body):
        sys.exit(f"FAIL: مش لاقي ترويسة الدالة {name} في التعريف")
    return pat.sub(lambda m: m.group(1) + "public." + impl + m.group(2), body, count=1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source-dsn", required=True)
    ap.add_argument("--current-dsn", required=True)
    ap.add_argument("--version", required=True,
                    help="رقم الترحيل، أو auto = أعلى رقم في مجلد الميجريشنز + ساعة، بشرط ألا يقل عن --min-version")
    ap.add_argument("--tree-dir", default="supabase/migrations",
                    help="مجلد ميجريشنات الشجرة اللي بيتحسب منه الرقم (مش مجلد المخرج)")
    ap.add_argument("--after-dsn", required=True,
                    help="بناء مطبَّق عليه التجديد — منه تتسجل بصمة كل جسم لحراسة الرجوع")
    ap.add_argument("--min-version", default="20261231130000",
                    help="أرضية الرقم: أداة التوليد بترفض أي رقم أقل منها (الافتراضي 20261231130000)")
    ap.add_argument("--name", default="money_impl_from_latest")
    ap.add_argument("--outdir", default="supabase/migrations")
    ap.add_argument("--functions", nargs="*", default=DEFAULT_FUNCS)
    a = ap.parse_args()

    if not re.fullmatch(r"\d{14}", a.min_version):
        sys.exit("FAIL: --min-version لازم 14 رقم")
    if a.version == "auto":
        a.version = next_version(a.tree_dir, a.min_version)
    if not re.fullmatch(r"\d{14}", a.version):
        sys.exit("FAIL: --version لازم 14 رقم أو auto")
    assert_unique(a.outdir, a.version, a.name)
    if a.version < a.min_version:
        sys.exit(f"FAIL: الرقم {a.version} أقل من الأرضية {a.min_version} — التوليد متوقف")

    new, old, changed, same, wrapped = [], [], [], [], []
    missing = []
    for sig in a.functions:
        src = defof(a.source_dsn, sig)
        cur = defof(a.current_dsn, "_money_impl_" + sig)
        if not src:
            missing.append(sig)
            continue
        if not cur:
            missing.append("_money_impl_" + sig)
            continue
        # لو التعريف المباشر نفسه بقى غلاف (بينادي _money_impl_*)، فالجسم الحالي هو الأحدث
        # أصلًا: مفيش تعديل مباشر بعده. تحويل الغلاف لجسم = نداء ذاتي، فبيتخطى.
        if "_money_impl_" + fn_name(sig) + "(" in src:
            wrapped.append(sig)
            continue

        body = _patch_body(sig, rename_to_impl(src, sig))
        # حارس مصدر أقدم من الجسم المطبَّق: لو الجسم الحالي فيه علامة اتساق
        # (`integrity`، من إصلاح لاحق) والجسم المولّد مافيهوش، فالمصدر من سلالة
        # أقدم — كتابته بتمسح الإصلاح بصمت. ده اللي كان بيحصل على الشجرة المدمجة
        # لما المصدر يبقى main95 (#96 بيحط العلامة في الجسم الداخلي).
        if "integrity" in cur and "integrity" not in body:
            sys.exit(f"FAIL: مصدر {sig} أقدم من الجسم المطبَّق — الجسم الحالي فيه integrity "
                     f"والمولّد لأ. التجديد بيمسح إصلاح لاحق — التوليد متوقف")
        # الفحص على متن الجسم بعد سطر التعريف (السطر الأول بيحمل الاسم نفسه).
        if "_money_impl_" + fn_name(sig) + "(" in body.split("\n", 1)[1]:
            sys.exit(f"FAIL: الجسم المولّد لـ{sig} بينادي نفسه — التوليد متوقف")
        new.append((sig, body))
        old.append((sig, cur))
        if body.strip() == cur.strip():
            same.append(sig)
        else:
            changed.append(sig)

    if missing:
        print("FAIL: التوقيعات دي مش موجودة — التوليد متوقف قبل أي كتابة:", file=sys.stderr)
        for m in missing:
            print("  " + m, file=sys.stderr)
        sys.exit(2)

    L = [f"-- {a.version}_{a.name}.sql",
         "-- تجديد أجسام _money_impl_* من أحدث تعريف مباشر في الشجرة.",
         "-- السبب: 20261216151000 حوّل دوال المال بالـRENAME، وأي تعديل بعد كده على الدالة",
         "-- المباشرة (زي 20261228182000 لعدّادات عروض الأسعار) مش بيوصل للجسم المولّد.",
         f"-- المدخل: بناء من الشجرة بلا حزم المصالحة ({a.source_dsn}) — مقروء بـpg_get_functiondef.",
         f"-- الدوال: {len(new)} · متطابقة أصلًا: {len(same)} · متغيرة: {len(changed)} · لسه غلاف في المصدر: {len(wrapped)}.",
         ""]
    for sig, body in new:
        L += [f"-- ===== _money_impl_{sig} =====", body + ";", ""]
    mig_text = "\n".join(L)

    # الغلاف نفسه كمان متسجل: #96 بيعدّل تعريف get_dashboard_overview، ولو نزل
    # بعد التوليد لازم الرجوع يرفض بدل ما يرجّع غلاف أحدث لصيغة أقدم.
    WRAPPER = "public.get_dashboard_overview()"
    fps = []
    out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-d", a.after_dsn, "-c",
                          f"select coalesce(md5(pg_get_functiondef('{WRAPPER}'::regprocedure)),'-')"],
                         capture_output=True, text=True)
    mw = out.stdout.strip()
    if out.returncode != 0 or not mw or mw == "-":
        sys.exit(f"FAIL: مقدرتش أقرا بصمة الغلاف {WRAPPER} من {a.after_dsn} — الحارس مش هيتكتب بلا بصمة")
    fps.append((WRAPPER, mw))
    for sig, _ in old:
        q = "public._money_impl_" + sig
        out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-d", a.after_dsn, "-c",
                              f"select coalesce(md5(pg_get_functiondef('{q}'::regprocedure)),'-')"],
                             capture_output=True, text=True)
        m = out.stdout.strip()
        if out.returncode != 0 or not m or m == "-":
            sys.exit(f"FAIL: مقدرتش أقرا بصمة {q} من {a.after_dsn} — الحارس مش هيتكتب بلا بصمة")
        fps.append((q, m))
    vals = ",\n    ".join(f"('{q}', '{m}')" for q, m in fps)

    R = [f"-- rollback: {a.version}_{a.name}",
         "-- حارس البصمة: كل جسم متسجل بmd5 وقت التوليد. لو اتغيّر بعده، الرجوع يرفض",
         "-- ويطبع البصمتين بدل ما يستبدل تعريف أحدث بلا ما حد يعرف.",
         "do $fp$", "declare r record; v_now text;", "begin",
         "  for r in select * from (values",
         "    " + vals,
         "  ) as t(sig, want) loop",
         "    execute format('select md5(pg_get_functiondef(%L::regprocedure))', r.sig) into v_now;",
         "    if v_now is distinct from r.want then",
         f"      raise exception 'rollback {a.version}: بصمة % اتغيرت — المتوقعة % والموجودة % — الرجوع متوقف', r.sig, r.want, v_now;",
         "    end if;", "  end loop;", "end $fp$;", ""]
    for sig, body in old:
        R += [f"-- ===== _money_impl_{sig} · قبل =====", body + ";", ""]
    rb_text = ensure_txn("\n".join(R))

    mig = os.path.join(a.outdir, f"{a.version}_{a.name}.sql")
    rb = os.path.join(a.outdir.replace("migrations", "rollbacks"), f"{a.version}_{a.name}_rollback.sql")
    written = []
    try:
        for path, text in ((mig, mig_text), (rb, rb_text)):
            fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", suffix=".tmp")
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(text)
            written.append((tmp, path))
        for tmp, path in written:
            os.replace(tmp, path)
        written = []
    finally:
        for tmp, _ in written:
            if os.path.exists(tmp):
                os.unlink(tmp)
    print(f"wrote {mig} and {rb}")
    print(f"متطابقة: {len(same)} · متغيرة: {len(changed)} · غلاف في المصدر (اتخطّت): {len(wrapped)}")
    for s in changed:
        print("  تغيّرت:", s)


if __name__ == "__main__":
    main()
