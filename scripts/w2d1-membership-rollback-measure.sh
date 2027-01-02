#!/usr/bin/env bash
# ============================================================================
# W2-D1 · قياس تراجع مسار إصلاح العضوية الافتراضية (مراجعة ٢ يناير)
# ----------------------------------------------------------------------------
# الحد اللي كان معلن: «تراجع العضوية غير مقيس». الملف اللي بيتراجع موجود
# (`supabase/rollbacks/20270101090000_w2_d1_default_tenant_repair.rollback.sql`)
# لكن مفيش حاجة بتشغّله وبتقيس إن الحالة رجعت — وملف تراجع محدش بيقيسه ورق.
#
# السكربت ده بيقيس الحلقة كاملة على قاعدة جاهزة (اللي البوابة بتبنيها):
#   ١) الحالة قبل: الدالة موجودة · security definer · search_path مثبّت ·
#      authenticated بس · بصمة مخطط · بصمة بيانات العضويات.
#   ٢) التراجع بيتطبّق فعليًا.
#   ٣) بعد التراجع: الدالة اتشالت · **صفر تغيير في بيانات العضويات** ·
#      المخطط اتغيّر (أثر التراجع مقيس، مش مفترض).
#   ٤) الترحيل بيتطبّق تاني.
#   ٥) بعد الإعادة: الدالة رجعت بنفس المنح، والمخطط رجع **بالحرف** للحالة الأولى.
#
# الضبط السالب مبني في القياس نفسه: لو ملف التراجع بقى بلا أثر (أو اتشال)،
# الخطوة (٣) بتفشل لأن المخطط ما اتغيّرش — يعني الفحص مش بيعدّي بصفر تغيير.
#
# الاستخدام: W2D1_MEMBERSHIP_DB="postgres://..." bash scripts/w2d1-membership-rollback-measure.sh
# ============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

DB="${W2D1_MEMBERSHIP_DB:-${DB:-}}"
if [ -z "$DB" ]; then
  echo "::error::W2-D1 membership rollback: مفيش قاعدة معلنة (W2D1_MEMBERSHIP_DB) — القياس مش هيحصل"
  exit 2
fi

PASS=0
FAILS=0
pass() { PASS=$((PASS + 1)); echo "PASS $1 — $2"; }
fail() { FAILS=$((FAILS + 1)); echo "FAIL $1 — $2"; }

q() { psql "$DB" -X -At -c "$1" 2>/dev/null; }

# اختيار الحزمة: **الأعلى رقمًا**، ورفض صريح لو فيه أكتر من حزمة بنفس الرقم.
resolve_migration() {
  local list dup m
  list=$(ls supabase/migrations/*_w2_d1_default_tenant_repair.sql 2>/dev/null | sort)
  if [ -z "$list" ]; then
    echo "::error::W2-D1 membership rollback: مفيش ترحيل إصلاح العضوية في supabase/migrations" >&2
    return 2
  fi
  dup=$(printf '%s\n' "$list" | sed -E 's#.*/([0-9]{14})_.*#\1#' | sort | uniq -d)
  if [ -n "$dup" ]; then
    echo "::error::W2-D1 membership rollback: أكتر من ترحيل إصلاح بنفس الرقم ($dup) — مش هخمّن" >&2
    return 2
  fi
  m=$(printf '%s\n' "$list" | tail -1)
  printf '%s' "$m"
}

MIG=$(resolve_migration) || exit 2
RB="supabase/rollbacks/$(basename "${MIG%.sql}").rollback.sql"
[ -f "$RB" ] || {
  echo "::error::W2-D1 membership rollback: ملف التراجع مش موجود: $RB"
  exit 2
}

FN='public.ensure_default_tenant(boolean)'

# --- (٠) شرط القياس: فيه عضويات فعلية. صفر صفوف = المقارنة هتعدّي وهي مش قايسة.
ROWS=$(q "select count(*) from public.user_tenants")
case "$ROWS" in
  '' | *[!0-9]*)
    echo "::error::W2-D1 membership rollback: مش قادر أقرا عدد العضويات (${ROWS:-?}) — القياس مش هيحصل"
    exit 2
    ;;
esac
if [ "$ROWS" -lt 1 ]; then
  echo "::error::W2-D1 membership rollback: مفيش صفوف عضوية على القاعدة (${ROWS:-?}) — مفيش حاجة تتقاس"
  exit 2
fi
echo "MODE=attached-db · user_tenants rows=$ROWS · migration=$(basename "$MIG")"

data_fp() {
  psql "$DB" -X -At -c "
    select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (
      select 'ut:' || t::text as x from public.user_tenants t
      union all
      select 'pf:' || p::text from public.profiles p
    ) s" 2>/dev/null
}
schema_fp() {
  psql "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > "$1"
  echo "lines=$(wc -l < "$1") md5=$(md5sum < "$1" | cut -d' ' -f1)"
}
fn_acl() {
  q "select coalesce(array_to_string(p.proacl, ','), 'NULL')
       from pg_proc p where p.oid = to_regprocedure('$FN')"
}

# --- (١) الحالة قبل
FN_EXISTS=$(q "select count(*) from pg_proc where oid = to_regprocedure('$FN')")
[ "$FN_EXISTS" = "1" ] && pass M1 "دالة الإصلاح موجودة قبل القياس" \
  || fail M1 "دالة الإصلاح مش موجودة أصلًا (count=${FN_EXISTS:-?}) — مفيش حاجة تتراجع"

FN_FLAGS=$(q "select p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), '')
                from pg_proc p where p.oid = to_regprocedure('$FN')")
case "$FN_FLAGS" in
  true\|*search_path=public*) pass M2 "security definer وsearch_path مثبّت ($FN_FLAGS)" ;;
  *) fail M2 "الدالة مش security definer أو search_path مش مثبّت ($FN_FLAGS)" ;;
esac

AUTH_OK=$(q "select has_function_privilege('authenticated', '$FN', 'EXECUTE')::text")
ANON_OK=$(q "select has_function_privilege('anon', '$FN', 'EXECUTE')::text")
if [ "$AUTH_OK" = "true" ] && [ "$ANON_OK" = "false" ]; then
  pass M3 "المنح: authenticated ينادي · anon ممنوع"
else
  fail M3 "المنح غلط: authenticated=$AUTH_OK · anon=$ANON_OK"
fi

ACL_BEFORE=$(fn_acl)
DATA_BEFORE=$(data_fp)
[ -n "$DATA_BEFORE" ] && [ "$DATA_BEFORE" != "EMPTY" ] \
  && pass M4 "بصمة بيانات العضويات قبل القياس مش فاضية (${DATA_BEFORE:0:12}…)" \
  || fail M4 "بصمة بيانات العضويات فاضية — المقارنة هتعدّي على لا شيء"
# (مراجعة ٢ يناير، الطلب ٢) **ضبط سالب لبصمة البيانات**: M9 بيثبت إن فحص المخطط
# يقدر يفشل، وما كانش فيه حاجة بتثبت إن `data_fp` نفسها بتتقيس. صف واحد بيتغيّر
# **جوّه معاملة بترجع**، والبصمة بتتقارن قبله وبعده. لو الاتنين زي بعض، البصمة
# ثابتة وM8 بتعدّي كذب.
NEG=$(psql "$DB" -X -At -c "
begin;
select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (
  select 'ut:' || t::text as x from public.user_tenants t
  union all select 'pf:' || p::text from public.profiles p) z;
update public.user_tenants
   set is_default = case when is_default then false else true end
 where (user_id, tenant_id) = (select user_id, tenant_id from public.user_tenants
                                order by user_id, tenant_id limit 1);
select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (
  select 'ut:' || t::text as x from public.user_tenants t
  union all select 'pf:' || p::text from public.profiles p) z;
rollback;" 2>/dev/null)
# بس سطور الـmd5: `psql -At` بيطبع كمان وسوم الأوامر (`BEGIN` · `UPDATE 1` ·
# `ROLLBACK`)، وأول نسخة من الفحص ده قارنت «BEGIN» بـmd5 — عدّت وهي مش قايسة حاجة.
NEG=$(printf '%s\n' "$NEG" | grep -E '^[0-9a-f]{32}$')
NEG_A=$(printf '%s\n' "$NEG" | sed -n 1p)
NEG_B=$(printf '%s\n' "$NEG" | sed -n 2p)
if [ -n "$NEG_A" ] && [ -n "$NEG_B" ] && [ "$NEG_A" != "$NEG_B" ]; then
  pass M4b "الضبط السالب: تغيير صف واحد بيغيّر بصمة البيانات (${NEG_A:0:8}… ← ${NEG_B:0:8}…)"
else
  fail M4b "بصمة البيانات ما اتغيّرتش بعد تغيير صف — data_fp مش قايس، وM8 بتعدّي كذب"
fi

SCHEMA_BEFORE=$(schema_fp /tmp/w2d1-mb-before.txt)
[ -s /tmp/w2d1-mb-before.txt ] \
  && pass M5 "بصمة المخطط قبل القياس مش فاضية ($SCHEMA_BEFORE)" \
  || fail M5 "بصمة المخطط فاضية — الفحص مش قايس حاجة"

# --- (٢) التراجع
if ! psql "$DB" -X -q -v ON_ERROR_STOP=1 -f "$RB" >/tmp/w2d1-mb-rollback.txt 2>&1; then
  fail M6 "تطبيق التراجع فشل — $(grep -i error /tmp/w2d1-mb-rollback.txt | head -2 | tr '\n' ' ' | cut -c1-400)"
else
  pass M6 "ملف التراجع اتطبّق ($RB)"
fi

# --- (٣) الحالة بعد التراجع
FN_AFTER=$(q "select count(*) from pg_proc where oid = to_regprocedure('$FN')")
[ "$FN_AFTER" = "0" ] && pass M7 "الدالة اتشالت بعد التراجع" \
  || fail M7 "الدالة لسه موجودة بعد التراجع (count=${FN_AFTER:-?})"

DATA_AFTER=$(data_fp)
[ "$DATA_AFTER" = "$DATA_BEFORE" ] && pass M8 "بيانات العضويات ما اتغيّرتش بالحرف بعد التراجع" \
  || fail M8 "بيانات العضويات اتغيّرت بعد التراجع — التراجع مش بلا أثر بياناتي"

SCHEMA_AFTER=$(schema_fp /tmp/w2d1-mb-rolledback.txt)
if cmp -s /tmp/w2d1-mb-before.txt /tmp/w2d1-mb-rolledback.txt; then
  fail M9 "المخطط ما اتغيّرش بعد التراجع — أثر التراجع مش مقيس (الضبط السالب)"
else
  pass M9 "المخطط اتغيّر بعد التراجع ($SCHEMA_AFTER) — الأثر مقيس"
fi

# --- (٤) الإعادة
if ! psql "$DB" -X -q -v ON_ERROR_STOP=1 -f "$MIG" >/tmp/w2d1-mb-reapply.txt 2>&1; then
  fail M10 "إعادة تطبيق الترحيل فشلت — $(grep -i error /tmp/w2d1-mb-reapply.txt | head -2 | tr '\n' ' ' | cut -c1-400)"
else
  pass M10 "الترحيل اتطبّق تاني ($(basename "$MIG"))"
fi

# --- (٥) الحالة بعد الإعادة
FN_BACK=$(q "select count(*) from pg_proc where oid = to_regprocedure('$FN')")
ACL_BACK=$(fn_acl)
if [ "$FN_BACK" = "1" ] && [ "$ACL_BACK" = "$ACL_BEFORE" ]; then
  pass M11 "الدالة رجعت بنفس المنح بعد الإعادة"
else
  fail M11 "الدالة/المنح مش زي الأول: count=$FN_BACK · acl قبل=$ACL_BEFORE · بعد=$ACL_BACK"
fi

# المقارنة الأخيرة بتطبّع **مفتاح OID** في سطور تعليقات الدوال بس: البصمة بتكتب
# `cmt|fn|<oid>|<md5>`، والتراجع بيعمل DROP والإعادة بتعمل CREATE ⇒ الدالة بتاخد
# OID جديد، فالسطر بيتحرك لمكانه الجديد وردمه مطابق. اللي بيتطبّع هو الـOID وحده؛
# نص التعليق (md5) بيفضل في المقارنة، فتعليق اتغيّر فعليًا لسه بيفشل.
norm_fp() { sed -E 's/^(cmt\|fn\|)[0-9]+(\|)/\1\2/' "$1" | sort > "$2"; }
SCHEMA_BACK=$(schema_fp /tmp/w2d1-mb-reapplied.txt)
norm_fp /tmp/w2d1-mb-before.txt /tmp/w2d1-mb-before.norm.txt
norm_fp /tmp/w2d1-mb-reapplied.txt /tmp/w2d1-mb-reapplied.norm.txt
if cmp -s /tmp/w2d1-mb-before.norm.txt /tmp/w2d1-mb-reapplied.norm.txt; then
  pass M12 "المخطط رجع للحالة اللي كانت قبل التراجع بالحرف (بعد تطبيع مفتاح OID في تعليقات الدوال) ($SCHEMA_BACK)"
else
  fail M12 "المخطط بعد الإعادة مش زي قبل التراجع"
  diff /tmp/w2d1-mb-before.norm.txt /tmp/w2d1-mb-reapplied.norm.txt | head -20
fi

echo "== النتيجة: $PASS نجح · $FAILS فشل من $((PASS + FAILS)) =="
[ "$FAILS" -eq 0 ] || exit 1
exit 0
