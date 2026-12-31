#!/usr/bin/env python3
"""اختبار اكتمال زوج (ميجريشن، rollback): نفس مجموعة التوقيعات في الاتنين.

يفشل لو توقيع في الميجريشن مالوش أثر في الـrollback، أو العكس.
المدى: الملفات الخمسة في هذه الحزمة. مش بديل عن مقارنة الكتالوج الكامل.
"""
import re, sys

PKGS = [
    ("20261231000000_functions_reconcile_published", "supabase/migrations", "supabase/rollbacks"),
    ("20261231000100_published_only_functions", "supabase/migrations", "supabase/rollbacks"),
    ("20261231000400_function_execute_grants_match_published", "supabase/migrations", "supabase/rollbacks"),
    ("20261231000300_posting_map_health_final_state", "supabase/migrations", "supabase/rollbacks"),
]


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
    sigs = set()
    for m in re.findall(r'^-- إرجاع main: (.+)$', t, re.M):
        sigs.add(norm(m))
    for m in re.findall(r'^-- ===== (.+?) · قبل=', t, re.M):
        sigs.add(norm(m))
    for m in re.findall(r"'(public\.[^']*\([^']*\))'", t):
        sigs.add(norm(m))
    for m in re.findall(r'(?:revoke all|grant execute) on function ([^ ]+\([^)]*\))', t):
        sigs.add(norm(m))
    for m in re.findall(r'to_regprocedure\(\'([^\']+)\'\)', t):
        sigs.add(norm(m))
    return sigs


def main():
    rc = 0
    for name, md, rd in PKGS:
        m = migration_sigs(f"{md}/{name}.sql")
        r = rollback_sigs(f"{rd}/{name}_rollback.sql")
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
