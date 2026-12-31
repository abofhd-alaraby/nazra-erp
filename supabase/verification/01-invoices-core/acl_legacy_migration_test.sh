#!/usr/bin/env bash
# الترحيل على قاعدة شايلة الجدولين القديمين: لازم يعدّي، ويشيل القديم، ويسجّل اللقطة.
# الاستخدام: acl_legacy_migration_test.sh <اسم قاعدة جديدة> <القالب>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}; TPL=${2:?اسم القالب}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q"
BASE=supabase/migrations/20270101070000_acl_baseline.sql

echo "# سجل — الترحيل على قاعدة فيها الجدول القديم"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# القالب : $TPL · القاعدة: $DB"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_legacy_migration_test.sh $DB $TPL"
echo
$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "\$ createdb -T $TPL $DB"
$PSQL -v ON_ERROR_STOP=1 -d "$DB" -c "
  create table public.nz_function_acl_baseline (function_name text primary key, expected_acl text, source text);
  insert into public.nz_function_acl_baseline values ('probe()','probe','legacy');
  create table public.nz_function_acl_allowlist (function_signature text primary key, reason text, approved_at timestamptz default now());
  insert into public.nz_function_acl_allowlist values ('old()','old',now());" >/dev/null
echo "قبل — القديم: $($PSQL -tAc "select count(*) from pg_tables where schemaname='public' and tablename='nz_function_acl_baseline'" -d "$DB") · اللقطة القديمة: $($PSQL -tAc "select count(*) from pg_tables where schemaname='public' and tablename='nz_function_acl_allowlist'" -d "$DB")"
echo
out=$($PSQL -v ON_ERROR_STOP=1 -d "$DB" -f "$BASE" 2>&1); rc=$?
echo "$out" | grep -E "ACL_SNAPSHOT|ERROR" | sed 's/^/  /'
echo "كود الخروج: $rc"
echo
echo "بعد — القديم: $($PSQL -tAc "select count(*) from pg_tables where schemaname='public' and tablename='nz_function_acl_baseline'" -d "$DB") (المطلوب ٠)"
echo "       اللقطة: $($PSQL -tAc "select count(*) from pg_tables where schemaname='public' and tablename='nz_function_acl_allowlist'" -d "$DB") (المطلوب ١)"
echo "       صفوف اللقطة: $($PSQL -tAc "select count(*) from public.nz_function_acl_allowlist" -d "$DB")"
echo "       صفوف معلّمة UNREVIEWED: $($PSQL -tAc "select count(*) from public.nz_function_acl_allowlist where review_status='UNREVIEWED'" -d "$DB")"
echo "       صفوف القديمة ('old()') باقية؟ $($PSQL -tAc "select count(*) from public.nz_function_acl_allowlist where function_signature='old()'" -d "$DB") (المطلوب ٠)"
echo "       منح تغيّرت؟ مفيش grant/revoke على الدوال في الترحيل: $(grep -cE '^\s*(grant|revoke) .*on function public\.(?!nz_assert)' "$BASE" 2>/dev/null || echo 0)"
