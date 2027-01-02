#!/usr/bin/env bash
# ============================================================================
# W2-D1 · قياس التراجع من **برّه** إطار الحزمة (مراجعة #101، البند ٦)
# ----------------------------------------------------------------------------
# الفحص القديم كان بيقارن تعريفات ومنح في إطار بيثبت إن الحزمة اشتغلت، مش إن
# التراجع رجّع الحالة. السكربت ده بياخد الحالة الكاملة (بصمة المخطط: دوال، منح،
# سياسات، جداول، مشغّلات، قيود، فهارس) **قبل** الحزمة، ويطبّق، ويرجع، ويقارن
# الحالة الأخيرة بالأولى. الأثر الإيجابي مقيس كمان (بعد ≠ قبل)، وجدول اللقطة
# لازم يكون اتشال. مفيش استنتاج من نجاح خطوة جوّه الحزمة.
#
# W2D1_BETWEEN (اختياري): أمر بيتنفّذ بعد التطبيق وقبل التراجع — البوابة بتحط
# فيه الاختبارات السلوكية، فتبقى نفس القياس ونفس التراجع في المسارين.
# الاستخدام: DB="postgres://..." [W2D1_BETWEEN='bash scripts/w2d1-tests.sh'] bash scripts/w2d1-rollback-measure.sh
# ============================================================================
set -uo pipefail
DB="${DB:?لازم DB}"
# (مراجعة الشريك) اختيار الحزمة: **الأعلى رقمًا**، ورفض صريح لو فيه أكتر من حزمة بنفس
# الرقم. الاختيار القديم (`ls | head -1`) كان بياخد **الأقدم**، فقياس التراجع والتعريف
# النافذ كانوا بيشيروا لحزمة تانية لو الشجرة فيها أكتر من واحدة.
resolve_migration() {
  local m="${W2D1_MIGRATION:-}" list dir
  if [ -z "$m" ]; then
    for dir in supabase/migrations /tmp/w2d1; do
      list=$(ls "$dir"/*_w2_d1_dashboard_tenant_scope.sql 2>/dev/null | sort)
      [ -n "$list" ] || continue
      local dup
      dup=$(printf '%s\n' "$list" | sed -E 's#.*/([0-9]{14})_.*#\1#' | sort | uniq -d)
      if [ -n "$dup" ]; then
        echo "::error::W2-D1: أكتر من حزمة W2-D1 بنفس الرقم ($dup) في $dir — مش هخمّن" >&2
        return 2
      fi
      m=$(printf '%s\n' "$list" | tail -1)
      break
    done
  fi
  printf '%s' "$m"
}
MIG=$(resolve_migration)
[ -n "$MIG" ] || { echo "::error::W2-D1 rollback: مفيش ترحيل الحزمة"; exit 2; }
ANCHOR=$(basename "$MIG")
fp() { psql "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > "$1"; echo "$1 lines=$(wc -l < "$1") md5=$(md5sum < "$1" | cut -d' ' -f1)"; }

fp /tmp/w2d1-rm-before.txt
# بصمة فاضية = الفحص مقاسش حاجة، ومقارنة صفر بصفر بتعدّي كذب. رفض صريح.
if [ ! -s /tmp/w2d1-rm-before.txt ]; then
  echo "::error::W2-D1 rollback: بصمة ما قبل الحزمة فاضية — الفحص مش قايس حاجة"
  exit 1
fi

# (مراجعة ١٠١، البند ١) **مالك الدوال**: كان برّه البصمة وبرّه أي فحص بعد التراجع،
# فدالة تقدر ترجع لمالك مختلف ومحدش يمسكها. دلوقتي:
#   ١) المالك جوّه سطر `fn|` في البصمة (سبع خانات) — والمقارنة قبل/بعد بتمسكه؛
#   ٢) ولقطة مالكين مستقلة بتتقارن **بعد التراجع** بالاسم، عشان الفشل يقول مين اتغيّر
#      بدل ما يقول «السطور مختلفة».
# فحص إن البصمة فعلًا شايلة المالك: لو حد شال العمود، الفحص ده بيفشل بدل ما يعدّي بصمت.
FN_FIELDS=$(awk -F'|' '/^fn\|/{print NF; exit}' /tmp/w2d1-rm-before.txt)
if [ "${FN_FIELDS:-0}" != "7" ]; then
  echo "::error::W2-D1 rollback: سطر fn في البصمة فيه ${FN_FIELDS:-0} خانة مش ٧ — مالك الدالة مش مقيس"
  exit 1
fi
psql "$DB" -X -At -F'|' -c "
  select p.oid::regprocedure::text || '|' || pg_get_userbyid(p.proowner)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private') order by 1" > /tmp/w2d1-fn-owner-before.txt 2>/dev/null
if [ ! -s /tmp/w2d1-fn-owner-before.txt ]; then
  echo "::error::W2-D1 rollback: لقطة مالك الدوال فاضية — مش هقارن صفر بصفر"
  exit 1
fi
echo "/tmp/w2d1-fn-owner-before.txt lines=$(wc -l < /tmp/w2d1-fn-owner-before.txt)"

# (مراجعة 101) مالك ومنح الدوال قبل الحزمة: فحص التعريف النافذ بيقارن منح الهدف باللي كان
# قبله — مش بيطبعها بس. الحزمة بتستخدم CREATE OR REPLACE، والمنح لازم تفضل زي ما هي.
psql "$DB" -X -At -F'|' -c "
  select p.oid::text || '|' || pg_get_userbyid(p.proowner) || '|' || coalesce(array_to_string(p.proacl, ','), 'NULL')
  from pg_proc p
  where p.oid in (to_regprocedure('public.get_dashboard_overview()'),
                  to_regprocedure('public._money_impl_get_dashboard_overview()'))" > /tmp/w2d1-acl-before.txt 2>/dev/null
echo "/tmp/w2d1-acl-before.txt lines=$(wc -l < /tmp/w2d1-acl-before.txt)"
export W2D1_ACL_BEFORE=/tmp/w2d1-acl-before.txt

if ! psql "$DB" -X -q -v ON_ERROR_STOP=1 -f "$MIG" > /tmp/w2d1-rm-apply.txt 2>&1; then
  echo "::error::W2-D1 rollback: التطبيق فشل — $(grep -i error /tmp/w2d1-rm-apply.txt | head -2 | tr '\n' ' ' | cut -c1-500)"
  exit 1
fi
fp /tmp/w2d1-rm-applied.txt

if [ -n "${W2D1_BETWEEN:-}" ]; then
  echo "== بين التطبيق والتراجع: $W2D1_BETWEEN"
  if ! bash -c "$W2D1_BETWEEN"; then echo "::error::W2-D1 rollback: الأمر بين التطبيق والتراجع فشل"; exit 1; fi
fi

if cmp -s /tmp/w2d1-rm-before.txt /tmp/w2d1-rm-applied.txt; then
  echo "::error::W2-D1 rollback: الحزمة ما غيّرتش البصمة — الأثر الإيجابي مش مقيس"
  exit 1
fi

if ! psql "$DB" -X -q -v ON_ERROR_STOP=1 -f "supabase/rollbacks/${ANCHOR%.sql}.rollback.sql" > /tmp/w2d1-rm-rb.txt 2>&1; then
  echo "::error::W2-D1 rollback: التراجع فشل — $(grep -i error /tmp/w2d1-rm-rb.txt | head -2 | tr '\n' ' ' | cut -c1-500)"
  exit 1
fi
fp /tmp/w2d1-rm-rolledback.txt

if ! cmp -s /tmp/w2d1-rm-before.txt /tmp/w2d1-rm-rolledback.txt; then
  echo "::error::W2-D1 rollback: الحالة بعد التراجع مش الحالة اللي كانت قبل الحزمة"
  diff /tmp/w2d1-rm-before.txt /tmp/w2d1-rm-rolledback.txt | head -40
  exit 1
fi

# (مراجعة ١٠١، البند ١) فحص المالك **بعد التراجع** بالاسم: البصمة بتمسك الفرق، والفحص
# ده بيقول مين اللي مالكه اتغيّر — ولو التراجع رجّع دالة بملاك تاني، الفحص بيفشل هنا
# حتى لو حد شال سطر المالك من البصمة في تعديل جاي.
psql "$DB" -X -At -F'|' -c "
  select p.oid::regprocedure::text || '|' || pg_get_userbyid(p.proowner)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private') order by 1" > /tmp/w2d1-fn-owner-after.txt 2>/dev/null
if ! cmp -s /tmp/w2d1-fn-owner-before.txt /tmp/w2d1-fn-owner-after.txt; then
  echo "::error::W2-D1 rollback: مالك دالة اتغيّر بعد التراجع"
  diff /tmp/w2d1-fn-owner-before.txt /tmp/w2d1-fn-owner-after.txt | head -20
  exit 1
fi
TARGET_OWNER=$(psql "$DB" -X -At -c "select pg_get_userbyid(proowner) from pg_proc where oid = to_regprocedure('public.get_dashboard_overview()')")
echo "::notice::W2-D1 rollback: مالك الدوال بعد التراجع = قبل الحزمة بالحرف ($(wc -l < /tmp/w2d1-fn-owner-after.txt) دالة) · مالك دالة اللوحة = $TARGET_OWNER"
# (مراجعة الشريك، تنازع اللقطة) الجدول ممكن يفضل موجود لو فيه لقطة حزمة W2-D1 تانية
# في نفس الشجرة — ده مش أثر لحزمة إحنا. المطلوب: **صفر صفوف بوسم حزمتنا**.
# خطوتين مش استعلام واحد: لو الجدول اتشال، أي استعلام بيرجع له بيفشل عند التخطيط
# حتى لو الـCASE مش هياخده — والفشل كان بيطلع «صفوف=?».
SNAP_TABLE=$(psql "$DB" -X -At -c "select coalesce(to_regclass('private.w2d1_definition_snapshot')::text,'NULL')")
if [ "$SNAP_TABLE" = "NULL" ]; then
  SNAP_ROWS=0
else
  SNAP_ROWS=$(psql "$DB" -X -At -c "select count(*) from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000'")
fi
if [ "${SNAP_ROWS:-x}" != "0" ]; then
  echo "::error::W2-D1 rollback: لقطة الحزمة لسه موجودة بعد التراجع (صفوف=${SNAP_ROWS:-?})"
  exit 1
fi
if [ "$SNAP_TABLE" != "NULL" ]; then
  echo "::notice::W2-D1 rollback: جدول اللقطة موجود وفيه صفوف حزمة تانية — صفر صفوف لحزمتنا"
fi
echo "::notice::W2-D1 rollback: قبل = بعد التراجع بالحرف · الأثر الإيجابي مقيس · اللقطة اتشالت"

# (٢ يناير، البند «تراجع العضوية») تراجع مسار إصلاح العضوية الافتراضية: ملفه كان
# موجود ومحدش بيشغّله. بيتشغّل من هنا عشان يبقى جوه البوابة الحاجزة نفسها.
# W2D1_MEMBERSHIP=0 بيوقف الخطوة (تشغيل محلي على قاعدة مش عليها الترحيل).
if [ "${W2D1_MEMBERSHIP:-1}" != "0" ] && [ -f scripts/w2d1-membership-rollback-measure.sh ]; then
  echo "== تراجع العضوية — قياس مستقل"
  W2D1_MEMBERSHIP_DB="$DB" bash scripts/w2d1-membership-rollback-measure.sh || {
    echo "::error::W2-D1 rollback: قياس تراجع العضوية فشل"
    exit 1
  }
fi
