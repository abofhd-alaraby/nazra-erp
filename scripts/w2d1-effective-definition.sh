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
# (مراجعة الشريك) زي قياس التراجع: **الأعلى رقمًا**، ورفض التكرار بنفس الرقم.
resolve_migration() {
  local m="${W2D1_MIGRATION:-}" list dir dup
  if [ -z "$m" ]; then
    for dir in supabase/migrations /tmp/w2d1; do
      list=$(ls "$dir"/*_w2_d1_dashboard_tenant_scope.sql 2>/dev/null | sort)
      [ -n "$list" ] || continue
      dup=$(printf '%s\n' "$list" | sed -E 's#.*/([0-9]{14})_.*#\1#' | sort | uniq -d)
      if [ -n "$dup" ]; then
        echo "::error::W2-D1 effective: أكتر من حزمة W2-D1 بنفس الرقم ($dup) في $dir — مش هخمّن" >&2
        return 2
      fi
      m=$(printf '%s\n' "$list" | tail -1)
      break
    done
  fi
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

# (مراجعة 101) خصائص التوقيع والأمان والمنح والغلاف — التعريف نص مش كفاية:
# الدالة ممكن تكون بنفس النص وبلا security definer أو بلا search_path مثبّت.
PROPS=$(psql "$DB" -X -tA -c "
  select string_agg(k || '=' || v, E'\n' order by k) from (
    select 'language' k, l.lanname v from pg_proc p join pg_language l on l.oid = p.prolang where p.oid = to_regprocedure('$TARGET')
    union all select 'security_definer', p.prosecdef::text from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'volatility', p.provolatile::text from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'config', coalesce(array_to_string(p.proconfig, ','), '') from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'arguments', pg_get_function_arguments(p.oid) from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'result', pg_get_function_result(p.oid) from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'owner', pg_get_userbyid(p.proowner) from pg_proc p where p.oid = to_regprocedure('$TARGET')
    union all select 'acl', coalesce(array_to_string(p.proacl, ','), 'NULL') from pg_proc p where p.oid = to_regprocedure('$TARGET')
  ) s")
echo "EFFECTIVE-DEFINITION: الخصائص النافذة:"
printf '%s\n' "$PROPS" | sed 's/^/  /'
check_prop() { # key expected
  local got
  got=$(printf '%s\n' "$PROPS" | sed -n "s/^$1=//p")
  if [ "$got" != "$2" ]; then
    echo "::error::W2-D1 effective: الخاصية $1 = «$got» مش «$2»"
    exit 1
  fi
}
# (مراجعة 101) المنح: مقارنة بقيمة متوقعة (اللي كانت قبل الحزمة)، مش طباعة بس.
# الهدف المتوقع بيجي من قياس التراجع؛ ولو مش موجود (تشغيل مستقل) الفحص بيقوله صريح
# بدل ما يدّعي إنه غطّى المنح.
TARGET_OID=$(psql "$DB" -X -At -c "select to_regprocedure('$TARGET')::oid")
OWNER_NOW=$(psql "$DB" -X -At -c "select pg_get_userbyid(p.proowner) from pg_proc p where p.oid = to_regprocedure('$TARGET')")
ACL_NOW=$(psql "$DB" -X -At -F'|' -c "
  select p.oid::text || '|' || pg_get_userbyid(p.proowner) || '|' || coalesce(array_to_string(p.proacl, ','), 'NULL')
  from pg_proc p where p.oid = to_regprocedure('$TARGET')")
if [ -n "${W2D1_ACL_BEFORE:-}" ] && [ -f "${W2D1_ACL_BEFORE}" ]; then
  ACL_WANT=$(grep -F "$TARGET_OID|" "$W2D1_ACL_BEFORE" | head -1)
  if [ -z "$ACL_WANT" ]; then
    echo "::error::W2-D1 effective: مفيش منح مسجّل للهدف $TARGET قبل الحزمة — مش هعتبره مطابق"
    exit 1
  fi
  if [ "$ACL_NOW" != "$ACL_WANT" ]; then
    echo "::error::W2-D1 effective: مالك/منح الهدف اتغيّروا — قبل: $ACL_WANT · بعد: $ACL_NOW"
    exit 1
  fi
  echo "EFFECTIVE-DEFINITION: مالك الهدف ($OWNER_NOW) ومنحه زي ما كانوا قبل الحزمة"
else
  # (مراجعة ١٠١، البند ١) التحذير كان **تحذير**: السكربت المنفرد كان بيطبع المنح
  # ويعدّي. يعني فحص «المنح والمالك ما اتغيّروش» كان ممكن يتخطى بلا ما حد يعرف.
  # الغياب بقى فشل صريح: الفحص مالوش معنى من غير الحالة اللي قبلها.
  echo "::error::W2-D1 effective: مفيش لقطة مالك/منح قبل الحزمة (W2D1_ACL_BEFORE) — الفحص مش هيقدر يقارن، ومش هيعدّي بالتحذير"
  echo "::error::W2-D1 effective: شغّله من scripts/w2d1-rollback-measure.sh (هو اللي بيسجل اللقطة قبل التطبيق) أو مرّر W2D1_ACL_BEFORE=<ملف اللقطة>"
  exit 1
fi

# (مراجعة الشريك) مقارنة المالك **بمالك محدَّد**، مش بأي مالك: مقارنة «قبل = بعد»
# بتمسك التغيير، لكنها بتقبل أي مالك ثابت (حتى لو غلط). الشرط هنا: المالك المتوقع
# (افتراضيًا postgres، وبيتغيّر بـW2D1_EXPECTED_OWNER).
EXPECTED_OWNER="${W2D1_EXPECTED_OWNER:-postgres}"
if [ "$OWNER_NOW" != "$EXPECTED_OWNER" ]; then
  echo "::error::W2-D1 effective: مالك الهدف «$OWNER_NOW» مش المالك المتوقع «$EXPECTED_OWNER»"
  exit 1
fi
echo "EFFECTIVE-DEFINITION: مالك الهدف مطابق للمتوقع ($EXPECTED_OWNER)"

check_prop language plpgsql
check_prop security_definer true
check_prop volatility s
check_prop arguments ""
check_prop result jsonb
if ! printf '%s\n' "$PROPS" | grep -q '^config=.*search_path=public'; then
  echo "::error::W2-D1 effective: search_path مش مثبّت على public"; exit 1
fi
# الغلاف: لو الدالة العامة غلاف، لازم الهدف يكون الجسم الداخلي والغلاف يفضل بيناديه.
if psql "$DB" -X -tA -c "select pg_get_functiondef('public.get_dashboard_overview()'::regprocedure)" | grep -q '_money_impl_get_dashboard_overview'; then
  if [ "$TARGET" != "public._money_impl_get_dashboard_overview()" ]; then
    echo "::error::W2-D1 effective: الغلاف موجود والهدف النافذ مش الجسم الداخلي ($TARGET)"; exit 1
  fi
  # (مراجعة 101) خصائص الغلاف نفسه شرط في وضع الغلاف — مش مفروضة في وضع بلا غلاف،
  # وده مكتوب صريح في الوثيقة بدل ما يتقري كإنها مقاسة هناك.
  WPROPS=$(psql "$DB" -X -tA -F'|' -c "
    select p.prosecdef::text || '|' || p.provolatile::text || '|' || coalesce(array_to_string(p.proconfig, ','), '') || '|' || pg_get_userbyid(p.proowner)
    from pg_proc p where p.oid = to_regprocedure('public.get_dashboard_overview()')")
  WANT_WPROPS=$(printf 'true|s|search_path=public|%s' "$(psql "$DB" -X -At -c "select pg_get_userbyid(p.proowner) from pg_proc p where p.oid = to_regprocedure('$TARGET')")")
  if [ "$WPROPS" != "$WANT_WPROPS" ]; then
    echo "::error::W2-D1 effective: خصائص الغلاف مش مطابقة — جه: $WPROPS · المتوقع: $WANT_WPROPS"
    exit 1
  fi
  echo "EFFECTIVE-DEFINITION: وضع الغلاف — الهدف هو الجسم الداخلي، والغلاف security definer/stabel/search_path مثبّت بنفس مالك الهدف"
fi

# العلامات في النص **النافذ**: مش في الملف، ولا في تعليق.
for pat in "ii.tenant_id = v_tenant" "p.tenant_id = v_tenant" "get_current_tenant()" "'integrity'" "'basis_rows'" "'unknown_cost_rows'" "v_line_revenue"; do
  if ! grep -qF "$pat" /tmp/w2d1-effective-body.sql; then
    echo "::error::W2-D1 effective: العلامة «$pat» مش في التعريف النافذ"
    exit 1
  fi
done
echo "EFFECTIVE-DEFINITION: تمام — نص التعريف النافذ = نص الحزمة، والعلامات كلها موجودة"
