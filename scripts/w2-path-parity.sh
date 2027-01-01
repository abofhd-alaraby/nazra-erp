#!/usr/bin/env bash
# ============================================================================
# W2 · بوابة تطابق المسارين (مراجعة #93، اعتراض ١٥)
# ----------------------------------------------------------------------------
# المساران: الترحيل المعتمد (supabase/migrations) و drizzle (drizzle/migrations).
# البوابة بتقارن **آخر تعريف** لكل كائن محروس في المسارين، وتفشل على أي فرق —
# فالضمانات ما بتبقاش معتمدة على ترتيب التطبيق.
# الاستخدام: scripts/w2-path-parity.sh
# ============================================================================
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
exec python3 - "$root" <<'PY'
import re, os, sys, hashlib
root = sys.argv[1]
OBJS = ['private.w2_can_read_permission_data','private.w2_can_read_tenant_permission_data',
        'private.w2_user_tenant','private.w2_share_tenant','private.w2_service_identity',
        'private.w2_role_row_writable','private.w2_is_admin_equivalent_role','public.has_role','public.is_admin_equivalent_custom_role',
        'public.explicit_section_deny']
def files(sub):
    d = os.path.join(root, sub)
    return sorted(os.path.join(d, x) for x in os.listdir(d) if x.endswith('.sql'))
def last_def(fs, name):
    schema, fn = name.split('.')
    pat = re.compile(r'create\s+or\s+replace\s+function\s+' + re.escape(schema) + r'\.' + re.escape(fn)
                     + r'\s*\(.*?\$function\$\s*;', re.S | re.I)
    out = None
    for f in fs:
        s = open(f, encoding='utf-8').read()
        for m in pat.finditer(s):
            out = (os.path.relpath(f, root), m.group(0))
    return out
def norm(t):
    return re.sub(r'\s+', ' ', t).strip().lower()
supa, drz = files('supabase/migrations'), files('drizzle/migrations')
fail = 0
for o in OBJS:
    a, b = last_def(supa, o), last_def(drz, o)
    if not a or not b:
        print(f"FAIL {o}: مسار ناقص (ترحيل={'موجود' if a else 'غايب'} · drizzle={'موجود' if b else 'غايب'})")
        fail += 1; continue
    ha, hb = hashlib.md5(norm(a[1]).encode()).hexdigest(), hashlib.md5(norm(b[1]).encode()).hexdigest()
    if ha != hb:
        print(f"FAIL {o}: التعريف مختلف — ترحيل {a[0]} ({ha[:8]}) · drizzle {b[0]} ({hb[:8]})")
        fail += 1
    else:
        print(f"PASS {o} ({ha[:8]})")
print(f"== النتيجة: {len(OBJS)-fail}/{len(OBJS)} كائن متطابق ==")
sys.exit(1 if fail else 0)
PY
