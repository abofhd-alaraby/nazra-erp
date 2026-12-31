#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""رجوع الحزمة بالسلسلة الكاملة، بقياس **بعد كل خطوة** لا عند النهاية بس.

البصمة بتشمل ما يكفي للحكم على الرجوع:
  الدوال: التوقيع · **نوع الإرجاع** · المالك · التطاير · SECURITY DEFINER ·
          STRICT · الإعدادات (search_path) · الصلاحيات · md5(prosrc)
  التريجرات · العروض المادية · سياسات RLS — وكل المخططات غير النظامية.

مفيش تطبيع: المقارنة على md5(prosrc) الخام. أي فرق نصي بيظهر، ومش بيتخفي.

كل خطوة رجوع بتتقارن بلقطة **ما قبل الترحيل المقابل**، فالفرق بيتنسب للملف
المسؤول مش للمجموع.
"""
import json, os, subprocess, sys, tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
os.chdir(ROOT)

PH = os.environ.get("PGHOST", "/tmp"); PP = os.environ.get("PGPORT", "5434")
PU = os.environ.get("PGUSER", "postgres")
SRC = os.environ.get("SRC_DB", "postgres")

FP_SQL = r"""
with fns as (
  select 'دالة '||n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as k,
         jsonb_build_object(
           'النوع', pg_get_function_result(p.oid),
           'المالك', pg_get_userbyid(p.proowner),
           'التطاير', p.provolatile,
           'SECURITY DEFINER', p.prosecdef,
           'STRICT', p.proisstrict,
           'الإعدادات', coalesce(array_to_json(p.proconfig)::text,'[]'),
           'الصلاحيات', coalesce(array_to_json(p.proacl)::text,'[]'),
           'الجسم', md5(p.prosrc)) as v
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname not in ('pg_catalog','information_schema','pg_toast')
), trg as (
  select 'تريجر '||n.nspname||'.'||c.relname||'.'||t.tgname as k,
         jsonb_build_object('الدالة', p.proname, 'النوع', t.tgtype,
                            'مفعّل', t.tgenabled) as v
  from pg_trigger t join pg_class c on c.oid=t.tgrelid
  join pg_namespace n on n.oid=c.relnamespace join pg_proc p on p.oid=t.tgfoid
  where not t.tgisinternal and n.nspname not in ('pg_catalog','information_schema','pg_toast')
), mv as (
  select 'عرض '||n.nspname||'.'||c.relname as k,
         jsonb_build_object('معمول', c.relispopulated,
                            'المالك', pg_get_userbyid(c.relowner)) as v
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where c.relkind='m' and n.nspname not in ('pg_catalog','information_schema','pg_toast')
), pol as (
  select 'سياسة '||n.nspname||'.'||c.relname||'.'||p.polname as k,
         jsonb_build_object('الأمر', p.polcmd,
                            'الأدوار', coalesce(array_to_json(p.polroles)::text,'[]'),
                            'الشرط', coalesce(pg_get_expr(p.polqual, p.polrelid),''),
                            'التحقق', coalesce(pg_get_expr(p.polwithcheck, p.polrelid),'')) as v
  from pg_policy p join pg_class c on c.oid=p.polrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname not in ('pg_catalog','information_schema','pg_toast')
)
select jsonb_object_agg(k, v)::text from (
  select * from fns union all select * from trg union all select * from mv union all select * from pol
) s;
"""


def psql(db, sql=None, path=None, check=True):
    cmd = ["psql", "-h", PH, "-p", PP, "-U", PU, "-d", db, "-X", "-q", "-tA", "-v", "ON_ERROR_STOP=1"]
    if path:
        cmd += ["-f", path]
    else:
        cmd += ["-c", sql]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise RuntimeError(r.stderr.strip()[:600])
    return r


def fingerprint(db):
    out = psql(db, FP_SQL).stdout.strip()
    return json.loads(out) if out else {}


def load_package():
    """[(migration, rollback)] بترتيب التطبيق، مع دعم ملف الرجوع المشترك."""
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
    """كل الفروق، مش عيّنة. بيرجّع [(مفتاح, نوع الفرق, قيم)]."""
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


def owner_file(key, rollbacks):
    """مين الملف المسؤول: آخر ملف رجوع بيعرّف الكائن ده."""
    name = key.split(" ", 1)[1]
    base = name.split("(")[0].split(".")[-1]
    hits = []
    for rb in rollbacks:
        p = os.path.join("supabase/rollbacks", rb)
        if os.path.exists(p):
            try:
                body = open(p, encoding="utf-8", errors="ignore").read().lower()
            except OSError:
                continue
            if base.lower() in body:
                hits.append(rb)
    return hits[-1] if hits else "—"


def main():
    db = sys.argv[1] if len(sys.argv) > 1 else "t_chain"
    pairs = load_package()
    psql("postgres", f'drop database if exists "{db}"', check=False)
    psql("postgres", f'create database "{db}" template "{SRC}"')

    # لقطة لكل حالة: قبل التطبيق، وبعد كل ترحيل
    snaps = [fingerprint(db)]
    for m, _ in pairs:
        psql(db, path=os.path.join("supabase/migrations", m))
        snaps.append(fingerprint(db))
    print(f"تطبيق: {len(pairs)} ترحيل · كائنات البصمة: {len(snaps[-1])}")

    # الرجوع بالترتيب المعاكس؛ كل ملف رجوع بيغطي ترحيلًا أو أكتر
    order = []            # [(rollback_file, earliest_index)]
    for i, (m, rb) in enumerate(pairs):
        for entry in order:
            if entry[0] == rb:
                entry[1] = min(entry[1], i)
                break
        else:
            order.append([rb, i])
    order.reverse()

    known = {}          # مفتاح → (نوع الفرق, الملف المسؤول, القيم)
    step_clean = 0
    step_dirty = 0
    new_total = 0
    print("\n— الرجوع خطوة بخطوة، وكل خطوة بتتقارن بما قبل الترحيل المقابل —")
    for n, (rb, earliest) in enumerate(order, 1):
        psql(db, path=os.path.join("supabase/rollbacks", rb))
        got = fingerprint(db)
        want = snaps[earliest]          # الحالة قبل أول ترحيل بيغطيه الملف ده
        d = diff(want, got)
        new = [x for x in d if x[0] not in known]
        for k, kind, vals in new:
            known[k] = (kind, rb, vals)
        new_total += len(new)
        if not d:
            step_clean += 1
            print(f"  ✔ {n:2d}. {rb}")
        else:
            step_dirty += 1
            tag = f" ({len(new)} جديد)" if new else " (كلها فروق معروفة من خطوة سابقة)"
            print(f"  ✘ {n:2d}. {rb}  ⇒ {len(d)} فرق{tag}")

    # الحكم على الحالة النهائية مقابل الأصل — مش على تراكم اللقطات
    final = diff(snaps[0], fingerprint(db))
    final_keys = {x[0] for x in final}
    mvs = [k for k in snaps[-1] if k.startswith("عرض ")]
    pop_end = sum(1 for k in mvs if fingerprint(db).get(k, {}).get("معمول") is True)
    pop_start = sum(1 for k in mvs if snaps[0].get(k, {}).get("معمول") is True)
    print(f"\nالعروض المادية populated: {pop_end}/{len(mvs)} (الأصل: {pop_start}/{len(mvs)})")
    print("\n— الفروق الباقية في الحالة النهائية، كل فرق مرة واحدة —")
    if not final:
        print("  (مفيش)")
    for k, kind, vals in final:
        rb = known.get(k, (None, "—", None))[1]
        print(f"  · {k}")
        print(f"    {kind}")
        print(f"    ظهر عند: {rb}")
        if vals[0] is not None and vals[1] is not None:
            for attr in sorted(set(vals[0]) | set(vals[1])):
                if vals[0].get(attr) != vals[1].get(attr):
                    print(f"      {attr}: {vals[0].get(attr)!r} ← {vals[1].get(attr)!r}")

    print()
    print(f"إحصاء: خطوات={len(order)} · مطابقة_تمامًا={step_clean} · فيها_فروق={step_dirty} · "
          f"فروق_جديدة={new_total} · كائنات_باقية={len(final)}")
    if not final:
        print(f"النتيجة: ✔ — السلسلة كاملة ({len(order)} ملف)، والحالة النهائية مطابقة للأصل في كل الكائنات")
        rc = 0
    else:
        print(f"النتيجة: ✘ — السلسلة اتنفّذت بالكامل ({len(order)} ملف)، "
              f"و{step_clean} خطوة فقط طابقت الحالة المتوقعة تمامًا، "
              f"و{len(final)} كائن باقٍ فيه فرق عن الأصل")
        rc = 1
    psql("postgres", f'drop database if exists "{db}"', check=False)
    return rc


if __name__ == "__main__":
    sys.exit(main())
