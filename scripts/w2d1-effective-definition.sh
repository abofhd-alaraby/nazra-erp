#!/usr/bin/env bash
# ============================================================================
# W2-D1 · التعريف **النافذ** مش نص الملف (مراجعة #101، البند ٤)
# ----------------------------------------------------------------------------
# الحارس النصي (scripts/w2d1-single-source.mjs) بيقيس نص ملفات الترحيل: إن أي
# تعريف لاحق شايل علامات D1. ده بيثبت نية الملف، مش اللي القاعدة شايفاه.
# السكربت ده بيقيس اللي اطبق فعلًا: بيقرا `pg_get_functiondef` للهدف النافذ
# (الدالة العامة أو الجسم الداخلي لو فيه غلاف)، ويقارن **نصه** بنص الجسم اللي
# الحزمة نفسها كتبته، ويشترط العلامات في النص النافذ.
# الاستخدام: DB="postgres://..." bash scripts/w2d1-effective-definition.sh
# ============================================================================
set -uo pipefail
DB="${DB:?لازم DB}"
resolve_migration() {
  local m="${W2D1_MIGRATION:-}"
  [ -n "$m" ] || m=$(ls supabase/migrations/*_w2_d1_dashboard_tenant_scope.sql 2>/dev/null | head -1)
  [ -n "$m" ] || m=$(ls /tmp/w2d1/*_w2_d1_dashboard_tenant_scope.sql 2>/dev/null | head -1)
  printf '%s' "$m"
}
# البوابة بتنقل ملف الحزمة برّه supabase/migrations قبل البناء (عشان متتطبقش مرتين)،
# فالمسار بيتحدد من W2D1_MIGRATION أو من المكانين.
MIG=$(resolve_migration)
if [ -z "$MIG" ]; then echo "::error::W2-D1 effective: مفيش ترحيل الحزمة"; exit 2; fi

python3 - "$MIG" > /tmp/w2d1-bundle-body.sql <<'PY'
import re, sys
src = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r"_body := \$body\$(.*?)\$body\$;", src, re.S)
if not m:
    sys.exit("W2-D1 effective: مفيش جسم الحزمة في الملف")
body = m.group(1).strip("\n")
# تطبيع: مسافات آخر السطر مش جزء من التعريف
print("\n".join(l.rstrip() for l in body.split("\n")).strip("\n"))
PY
[ -s /tmp/w2d1-bundle-body.sql ] || { echo "::error::W2-D1 effective: جسم الحزمة فاضي"; exit 2; }

TARGET=$(psql "$DB" -X -tA -c "select case when pg_get_functiondef('public.get_dashboard_overview()'::regprocedure) ~ '_money_impl_get_dashboard_overview' then 'public._money_impl_get_dashboard_overview()' else 'public.get_dashboard_overview()' end")
if [ -z "$TARGET" ]; then echo "::error::W2-D1 effective: مقدرتش أحدد الهدف النافذ"; exit 2; fi
echo "EFFECTIVE-DEFINITION: الهدف النافذ = $TARGET"

psql "$DB" -X -tA -c "select pg_get_functiondef(to_regprocedure('$TARGET'))" > /tmp/w2d1-effective-def.txt
python3 - <<'PY' > /tmp/w2d1-effective-body.sql
s = open('/tmp/w2d1-effective-def.txt', encoding='utf-8').read()
i = s.index('$function$') + len('$function$')
j = s.rindex('$function$')
body = s[i:j].strip("\n")
print("\n".join(l.rstrip() for l in body.split("\n")).strip("\n"))
PY
if ! diff -q /tmp/w2d1-bundle-body.sql /tmp/w2d1-effective-body.sql >/dev/null; then
  echo "::error::W2-D1 effective: التعريف النافذ مش نص الحزمة"
  diff /tmp/w2d1-bundle-body.sql /tmp/w2d1-effective-body.sql | head -20
  exit 1
fi

# العلامات في النص **النافذ**: مش في الملف، ولا في تعليق.
for pat in "ii.tenant_id = v_tenant" "p.tenant_id = v_tenant" "get_current_tenant()" "'integrity'" "'basis_rows'" "'unknown_cost_rows'" "v_line_revenue"; do
  if ! grep -qF "$pat" /tmp/w2d1-effective-body.sql; then
    echo "::error::W2-D1 effective: العلامة «$pat» مش في التعريف النافذ"
    exit 1
  fi
done
echo "EFFECTIVE-DEFINITION: تمام — نص التعريف النافذ = نص الحزمة، والعلامات كلها موجودة"
