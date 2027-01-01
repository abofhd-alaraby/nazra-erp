#!/usr/bin/env python3
"""اختبار اكتمال زوج (ميجريشن، rollback): نفس مجموعة التوقيعات في الاتنين.

يفشل لو توقيع في الميجريشن مالوش أثر في الـrollback، أو العكس.
المدى: كل زوج موجود فعلاً في الشجرة (اكتشاف من أسماء الملفات، مش قايمة مكتوبة بالإيد).
مش بديل عن مقارنة الكتالوج الكامل.
"""
import re, sys
from pathlib import Path

MIG_DIR, RB_DIR = "supabase/migrations", "supabase/rollbacks"


def discover():
    """كل rollback في الحزمة لازم يكون له ميجريشن بنفس الاسم — والعكس."""
    # المستودع فيه اصطلاحين للاسم: `<v>_<name>_rollback.sql` و`<v>_<name>.rollback.sql`.
    rbs = sorted(
        (p.name[:-len("_rollback.sql")] if p.name.endswith("_rollback.sql")
         else p.name[:-len(".rollback.sql")])
        for p in Path(RB_DIR).glob("20261231*")
        if p.name.endswith("_rollback.sql") or p.name.endswith(".rollback.sql")
    )
    migs = sorted(p.name[:-4] for p in Path(MIG_DIR).glob("20261231*.sql"))
    missing_mig = [r for r in rbs if r not in migs]
    missing_rb = [m for m in migs if m not in rbs]
    if missing_mig or missing_rb:
        print("FAIL: زوج ناقص — rollback بلا ميجريشن:", missing_mig, "· ميجريشن بلا rollback:", missing_rb)
        raise SystemExit(1)
    return [(n, MIG_DIR, RB_DIR) for n in migs]


PKGS = discover()


def norm(sig):
    """public.f(a, b) / f(a,b) -> f(a,b) — بلا مخطط، بلا مسافات."""
    sig = sig.strip()
    sig = re.sub(r'^(public|private)\.', '', sig)
    return re.sub(r'\s+', '', sig).lower()


def migration_sigs(path):
    t = open(path, encoding="utf-8").read()
    sigs = set()
    # عناوين الكتل: -- ===== key =====  أو  -- ===== key · تفاصيل =====
    for m in re.findall(r'^-- ===== (.+?) =====$', t, re.M):
        sigs.add(norm(m.split(" · ")[0]))
    # ملف يعرّف دالة واحدة بلا عنوان: خُد توقيع أول CREATE
    for m in re.findall(r'CREATE OR REPLACE FUNCTION\s+([\w.]+)\s*\(([^)]*)\)', t):
        name, args = m
        types = []
        for a in args.split(","):
            a = a.strip()
            if not a or a.lower().startswith("out "):
                continue
            a = re.sub(r'^(in|inout|variadic)\s+', '', a, flags=re.I)
            a = re.sub(r'\s+DEFAULT\s+.*$', '', a, flags=re.I)
            parts = a.split(None, 1)
            types.append(parts[1] if len(parts) == 2 else parts[0])
        sigs.add(norm(f"{name}({', '.join(types)})"))
    return sigs


def rollback_sigs(path):
    t = open(path, encoding="utf-8").read()
    # بلوك حارس البصمة بيتشال قبل العد: التوقيع اللي بيتحرس مش بالضرورة بيتستعاد.
    # الحارس بيمنع الرجوع لو الهدف اتغيّر؛ مش معناه إن الميجريشن بيكتبه.
    t = re.sub(r"do \$fp\$.*?end \$fp\$;", "", t, flags=re.S)
    sigs = set()
    for m in re.findall(r'^-- إرجاع main: (.+)$', t, re.M):
        sigs.add(norm(m))
    for m in re.findall(r'^-- ===== (.+?) · قبل\s*=', t, re.M):
        sigs.add(norm(m))
    for m in re.findall(r"'(public\.[^']*\([^']*\))'", t):
        sigs.add(norm(m))
    for m in re.findall(r'(?:revoke all|grant execute) on function ([^ ]+\([^)]*\))', t):
        sigs.add(norm(m))
    for m in re.findall(r'to_regprocedure\(\'([^\']+)\'\)', t):
        sigs.add(norm(m))
    return sigs



OBJ = re.compile(r'(?:constraint|table|function|type|view)\s+([\w.\"]+)', re.I)


def objects(path):
    """أسماء الكائنات اللي الملف بيلمسها — للزوج اللي مالوش توقيعات (زي قيد)."""
    return {m.lower().strip('"') for m in OBJ.findall(open(path, encoding="utf-8").read())}


def main():
    rc = 0
    for name, md, rd in PKGS:
        mig = f"{md}/{name}.sql"
        rb = f"{rd}/{name}_rollback.sql"
        if not Path(rb).exists():
            rb = f"{rd}/{name}.rollback.sql"
        m = migration_sigs(mig)
        r = rollback_sigs(rb)
        if not m and r:
            # ميجريشن بيعرّف الدالة ديناميكيًا (EXECUTE): التوقيع مش في نص CREATE.
            # الشرط المعقول إن كل توقيع في الـrollback مذكور حرفيًا في الميجريشن.
            txt = open(mig, encoding="utf-8").read()
            missing_lit = sorted(x for x in r if x.split("(")[0] not in txt)
            ok = not missing_lit
            rc = rc or (0 if ok else 1)
            print(f"{'OK  ' if ok else 'FAIL'} {name}: تعريف ديناميكي · توقيعات الـrollback={len(r)} · مش مذكورة={missing_lit}")
            continue
        if not m and not r:
            # زوج بلا توقيعات (زي توسيع قيد): الشرط إن كل كائن الميجريشن بيلمسه
            # الـrollback كمان — مش إن الاتنين فاضيين وخلاص.
            mo, ro = objects(mig), objects(rb)
            ok = (mo <= ro) if mo else True   # ميجريشن فاضي بلا كائنات: مفيش زوج يتقارن
            rc = rc or (0 if ok else 1)
            print(f"{'OK  ' if ok else 'FAIL'} {name}: بلا توقيعات · كائنات الميجريشن={len(mo)} · في الـrollback={len(mo & ro)} · ناقص={sorted(mo - ro)}")
            continue
        miss = m - r
        extra = r - m
        ok = not miss and not extra
        if not ok:
            rc = 1
        print(f"{'OK  ' if ok else 'FAIL'} {name}: ميجريشن={len(m)} · rollback={len(r)} · ناقص={len(miss)} · زايد={len(extra)}")
        for x in sorted(miss):
            print("   ناقص في الـrollback:", x)
        for x in sorted(extra):
            print("   زايد في الـrollback:", x)
    return rc


if __name__ == "__main__":
    sys.exit(main())
