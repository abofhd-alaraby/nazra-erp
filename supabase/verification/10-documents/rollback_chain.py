#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""سلسلة الرجوع — **تشخيص، مش حكم نهائي.**

النطاق الفعلي أربع فئات بس، مش الموجة كلها:
  (١) الدوال في كل المخططات غير النظامية — التوقيع · نوع الإرجاع · المالك ·
      (المالك مقصود: تغييره بيغيّر الصلاحيات. تغيير مالك = تحديث خط الأساس بقرار
       مقصود ومراجعة، مش إنذار زائد ومش يعدّي صامت — see docs/governance/migration-policy.md) ·
      التطاير · SECURITY DEFINER · STRICT · الإعدادات · الصلاحيات · md5(prosrc)
  (٢) التريجرات غير الداخلية
  (٣) العروض المادية (الوجود والتعمير)
  (٤) سياسات RLS
مش داخل النطاق: الجداول والأعمدة والفهارس والقيود والمنح على الجداول والبيانات.

أكواد الخروج:
  0  كل خطوة رجعت لحالتها المتوقعة
  1  فيه فرق، وكل فرق منسوب لملف **مؤكد**
  2  امتناع: فيه فرق بلا مسؤول مؤكد، أو ترحيل بلا أثر أمامي ⇒ مش قادر أحكم
  3  انهيار الأداة (مش فرق)
"""
import json, os, re, subprocess, sys, traceback
from datetime import datetime

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
os.chdir(ROOT)

PH = os.environ.get("PGHOST", "/tmp"); PP = os.environ.get("PGPORT", "5434")
PU = os.environ.get("PGUSER", "postgres")
SRC = os.environ.get("SRC_DB", "postgres")

FP_SQL = r"""
with fns as (
  select 'دالة '||n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as k,
         jsonb_build_object('النوع', pg_get_function_result(p.oid),
           'المالك', pg_get_userbyid(p.proowner), 'التطاير', p.provolatile,
           'SECURITY DEFINER', p.prosecdef, 'STRICT', p.proisstrict,
           'الإعدادات', coalesce(array_to_json(p.proconfig)::text,'[]'),
           'الصلاحيات', case when p.proacl is null then 'DEFAULT' else array_to_json(p.proacl)::text end,
           'الجسم', md5(p.prosrc)) as v
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname not in ('pg_catalog','information_schema','pg_toast')
), trg as (
  select 'تريجر '||n.nspname||'.'||c.relname||'.'||t.tgname as k,
         jsonb_build_object('الدالة', p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
                            'النوع', t.tgtype, 'مفعّل', t.tgenabled,
                            'قابل_للتأجيل', t.tgdeferrable, 'مؤجّل', t.tginitdeferred) as v
  from pg_trigger t join pg_class c on c.oid=t.tgrelid
  join pg_namespace n on n.oid=c.relnamespace join pg_proc p on p.oid=t.tgfoid
  where not t.tgisinternal and n.nspname not in ('pg_catalog','information_schema','pg_toast')
), mv as (
  select 'عرض '||n.nspname||'.'||c.relname as k,
         jsonb_build_object('معمول', c.relispopulated, 'المالك', pg_get_userbyid(c.relowner)) as v
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where c.relkind='m' and n.nspname not in ('pg_catalog','information_schema','pg_toast')
), pol as (
  select 'سياسة '||n.nspname||'.'||c.relname||'.'||p.polname as k,
         jsonb_build_object('الأمر', p.polcmd, 'متساهلة', p.polpermissive,
           'الأدوار', coalesce(array_to_json(p.polroles)::text,'[]'),
           'الشرط', coalesce(pg_get_expr(p.polqual, p.polrelid),''),
           'التحقق', coalesce(pg_get_expr(p.polwithcheck, p.polrelid),'')) as v
  from pg_policy p join pg_class c on c.oid=p.polrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname not in ('pg_catalog','information_schema','pg_toast')
)
select jsonb_object_agg(k, v)::text from (
  select * from fns union all select * from trg union all select * from mv union all select * from pol) s;
"""


def psql(db, sql=None, path=None, check=True):
    cmd = ["psql", "-h", PH, "-p", PP, "-U", PU, "-d", db, "-X", "-q", "-tA", "-v", "ON_ERROR_STOP=1"]
    cmd += ["-f", path] if path else ["-c", sql]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise RuntimeError(f"psql فشل: {r.stderr.strip()[:400]}")
    return r


def fingerprint(db):
    out = psql(db, FP_SQL).stdout.strip()
    return json.loads(out) if out else {}


def cats(fp):
    c = {"دالة": 0, "تريجر": 0, "عرض": 0, "سياسة": 0}
    for k in fp:
        for name in c:
            if k.startswith(name + " "):
                c[name] += 1
    return c


def load_package():
    pairs = []
    for line in open("scripts/audits/package-migrations.txt", encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if "->" in line:
            m, rb = [x.strip() for x in line.split("->", 1)]
        else:
            m, rb = line, line[:-4] + ".rollback.sql"
        pairs.append((m, rb))
    return pairs


def diff(a, b):
    out = []
    for k in sorted(set(a) | set(b)):
        if k not in a:
            out.append((k, "موجود بعد الرجوع بس", (None, b[k])))
        elif k not in b:
            out.append((k, "راح بعد الرجوع", (a[k], None)))
        elif a[k] != b[k]:
            attrs = sorted(set(a[k]) | set(b[k]))
            changed = [x for x in attrs if a[k].get(x) != b[k].get(x)]
            out.append((k, "اتغيّر: " + ", ".join(changed), (a[k], b[k])))
    return out


def defines(rb_path, key):
    """هل ملف الرجوع بيعرّف الكائن ده فعلًا؟ العزو من نص الملف، مش من التخمين."""
    if not os.path.exists(rb_path):
        return False
    body = open(rb_path, encoding="utf-8", errors="ignore").read().lower()
    name = key.split(" ", 1)[1].split("(")[0].split(".")[-1].lower()
    if not name:
        return False
    if key.startswith("عرض "):
        # العرض بيتغيّر بالتعمير كمان، مش بالإنشاء بس
        pat = r"(create materialized view|refresh materialized view)[^;]*\b" + re.escape(name) + r"\b"
    else:
        pat = (r"(create (or replace )?(function|trigger|policy))[^;]*\b" + re.escape(name) + r"\b")
    return re.search(pat, body, re.S) is not None


ALLOWED = re.compile(r"^t_chain_[a-z0-9]{1,24}$")


def main():
    # ── الرفض قبل أي أثر: مفيش createdb ولا dropdb قبل الفحص ده ──────────────
    if len(sys.argv) < 2 or not sys.argv[1].strip():
        return None, [("المدخل", "مفيش اسم قاعدة صريح — الأداة مش بتخمّن هدفًا")]
    db = sys.argv[1].strip()
    if db in ("postgres", "template0", "template1") or db == SRC:
        return None, [("الهدف", f"'{db}' قاعدة محظورة — مش هدف اختبار")]
    if not ALLOWED.match(db):
        return None, [("الهدف", f"'{db}' خارج النمط المسموح t_chain_<معرّف تشغيل>")]
    if psql("postgres", f"select 1 from pg_database where datname='{db}'").stdout.strip() == "1":
        return None, [("الهدف", f"'{db}' موجودة بالفعل — مش هلمسها. هدف التشغيل لازم يكون جديدًا")]

    pairs = load_package()
    print("# سلسلة الرجوع — **تشخيص، مش حكم نهائي**")
    commit = subprocess.run(["git","rev-parse","HEAD"],capture_output=True,text=True).stdout.strip()
    tree = subprocess.run(["git","rev-parse","HEAD^{tree}"],capture_output=True,text=True).stdout.strip()
    print(f"# الكوميت: {commit}  ·  الشجرة: {tree}  ·  الوقت: {datetime.now().isoformat(timespec='seconds')}")
    print(f"# الخادم: {psql('postgres','select version()').stdout.strip()[:80]}")
    print(f"# القالب/المرجع: {SRC}  ·  قاعدة العمل: {db}")
    print(f"# النطاق: ٤ فئات — الدوال · التريجرات غير الداخلية · العروض المادية · سياسات RLS")
    print("# خارج النطاق: الجداول والأعمدة والفهارس والقيود ومنح الجداول والبيانات")
    print()

    if not pairs:
        print("\nالنتيجة: ؟ امتناع — قايمة الحزمة فاضية. مفيش حاجة أقيسها.")
        return None, [("قايمة الحزمة", "فاضية")]
    psql("postgres", f'create database "{db}" template "{SRC}"')
    if psql("postgres", f"select 1 from pg_database where datname='{db}'").stdout.strip() != "1":
        raise RuntimeError(f"قاعدة الاختبار {db} مااتعملتش — ومفيش تنظيف هيحصل")
    global CREATED_BY_US, DB_NAME
    CREATED_BY_US = True
    DB_NAME = db

    snaps = [fingerprint(db)]
    fwd = []                      # هل الترحيل غيّر حاجة؟
    for m, _ in pairs:
        psql(db, path=os.path.join("supabase/migrations", m))
        snaps.append(fingerprint(db))
        fwd.append(snaps[-1] != snaps[-2])
    print(f"تطبيق: {len(pairs)} ترحيل · الفئات: {cats(snaps[-1])}")
    print(f"أثر أمامي: {sum(fwd)} ترحيل غيّر البصمة · {len(fwd)-sum(fwd)} ماغيّروش")
    if sum(fwd) == 0:
        print("\nالنتيجة: ؟ امتناع — ولا ترحيل غيّر البصمة. القراءة أو القايمة مش سليمة، "
              "والرجوع مش بيتحكم عليه بدليل فاضي.")
        return None, [("كل الترحيلات", "صفر أثر أمامي")]

    order = []
    for i, (m, rb) in enumerate(pairs):
        for e in order:
            if e[0] == rb:
                e[1] = min(e[1], i); break
        else:
            order.append([rb, i])
    order.reverse()

    known, abstain, step_clean, step_dirty, new_total = {}, [], 0, 0, 0
    print("\n— الرجوع خطوة بخطوة (تشخيصي: كل خطوة بتتقارن بلقطة ما قبل الترحيل المقابل) —")
    for n, (rb, earliest) in enumerate(order, 1):
        psql(db, path=os.path.join("supabase/rollbacks", rb))
        got = fingerprint(db)
        want = snaps[earliest]
        d = diff(want, got)
        new = [x for x in d if x[0] not in known]
        new_total += len(new)
        for k, kind, vals in new:
            conf = defines(os.path.join("supabase/rollbacks", rb), k)
            known[k] = (kind, rb, vals, conf)
            if not conf:
                abstain.append((k, rb))
        if not fwd[earliest]:
            abstain.append((f"الترحيل {pairs[earliest][0]}", rb))
            print(f"  ⚠ {n:2d}. {rb} — الترحيل ماغيّرش البصمة ⇒ مفيش أثر أمامي أتأكد منه")
        elif not d:
            step_clean += 1
            print(f"  ✔ {n:2d}. {rb}")
        else:
            step_dirty += 1
            tag = f" ({len(new)} جديد)" if new else " (كلها معروفة من خطوة سابقة)"
            print(f"  ✘ {n:2d}. {rb}  ⇒ {len(d)} فرق{tag}")

    end = fingerprint(db)
    final = diff(snaps[0], end)

    # فحص مسمّى للعروض المادية: المقام من المرجع، مش من اتحاد الحالتين
    ref_mvs = {k for k in snaps[0] if k.startswith("عرض ")}
    end_mvs = {k for k in end if k.startswith("عرض ")}
    mv_check = "✔" if ref_mvs == end_mvs else "✘"
    pop_ref = sum(1 for k in ref_mvs if snaps[0][k].get("معمول") is True)
    pop_end = sum(1 for k in end_mvs if end.get(k, {}).get("معمول") is True)
    print(f"\nفحص مسمّى — العروض المادية: {mv_check} الوجود {len(end_mvs)}/{len(ref_mvs)} "
          f"· معمول {pop_end} بعد الرجوع مقابل {pop_ref} في المرجع")
    if ref_mvs != end_mvs:
        for k in sorted(ref_mvs - end_mvs):
            print(f"    راح: {k}")
        for k in sorted(end_mvs - ref_mvs):
            print(f"    ظهر: {k}")

    print("\n— الفروق الباقية في الحالة النهائية —")
    if not final:
        print("  (مفيش)")
    for k, kind, vals in final:
        kind2, rb, _, conf = known.get(k, (kind, "—", vals, False))
        print(f"  · {k}")
        print(f"    {kind2}")
        print(f"    المسؤول: {rb}  [{'مؤكد من نص الملف' if conf else 'غير مؤكد'}]")
        if vals[0] is not None and vals[1] is not None:
            for attr in sorted(set(vals[0]) | set(vals[1])):
                if vals[0].get(attr) != vals[1].get(attr):
                    print(f"      {attr}: {vals[0].get(attr)!r} ← {vals[1].get(attr)!r}")

    print()
    print(f"إحصاء: خطوات={len(order)} · مطابقة_تمامًا={step_clean} · فيها_فروق={step_dirty} · "
          f"فروق_جديدة={new_total} · كائنات_باقية={len(final)} · امتناع={len(abstain)}")
    return final, abstain


CREATED_BY_US = False
DB_NAME = None

if __name__ == "__main__":
    rc = 3
    try:
        final, abstain = main()
        if abstain:
            print("\n— امتناع (مش فشل ومش نجاح) —")
            for what, why in abstain:
                print(f"  ؟ {what}  ←  {why}")
            print("\nالنتيجة: ؟ امتناع — مش حكم.")
            rc = 2
        elif final:
            print(f"\nالنتيجة: ✘ — {len(final)} كائن باقٍ فيه فرق عن الأصل، وكلهم منسوبين بملف مؤكد.")
            rc = 1
        else:
            print("\nالنتيجة: ✔ — كل الكائنات في النطاق رجعت لحالة الأصل.")
            rc = 0
    except Exception:
        print("\nالنتيجة: ⚠ انهيار الأداة — ده مش فرق، ده خطأ في التشغيل.")
        traceback.print_exc()
        rc = 3
    finally:
        # التنظيف بس لو إحنا اللي أنشأنا القاعدة في التشغيل ده
        if CREATED_BY_US and DB_NAME:
            subprocess.run(["psql","-h",PH,"-p",PP,"-U",PU,"-d","postgres","-X","-q",
                            "-c",f'drop database if exists "{DB_NAME}"'], capture_output=True)
            still = subprocess.run(["psql","-h",PH,"-p",PP,"-U",PU,"-d","postgres","-X","-tA","-q",
                                    "-c",f"select count(*) from pg_database where datname='{DB_NAME}'"],
                                   capture_output=True, text=True).stdout.strip()
            print(f"# تنظيف: {'✔ اتسقطت' if still == '0' else '✘ لسه موجودة: ' + still}")
        else:
            print("# تنظيف: مفيش — التشغيل ده مانشأش قاعدة")
    sys.exit(rc)
