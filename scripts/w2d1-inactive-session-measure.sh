#!/usr/bin/env bash
# ============================================================================
# W2-D1 · قياس مستقل لسحب الجلسة على الخادم (حساب موقوف)
# ----------------------------------------------------------------------------
# (مراجعة الشريك على #101) الوصف كان بيقول إن `useAuth.enforceActivation` بيسحب
# الجلسة قبل رسم اللوحة، وإن `ACCOUNT_INACTIVE` احتياطي — وده **ترتيب في العميل
# مش مقيس**. اللي بيتقاس هنا هو الحاجز اللي تحته: هل الخادم نفسه بيرفض يرجّع بيانات
# لحساب موقوف، حتى لو العميل ما سحبش الجلسة؟
#
# بيبني قاعدة جديدة من الترحيلات + التجهيز، وبيقيس سبع حالات، ويفشل صريح لو أي
# حالة طلعت على غير المتوقع. مفيش كتابة على أي قاعدة منشورة: القاعدة بتتعمل هنا.
#
# الاستخدام: bash scripts/w2d1-inactive-session-measure.sh
# شرط: PostgreSQL محلي + متغيرات الاتصال القياسية (PGHOST/PGPORT/PGUSER).
# ============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2
SCAFFOLD="${W2D1_SCAFFOLD:-/tmp/harness/supabase_scaffold.sql}"

FAILS=0
TOKEN="guard$(date +%s)$$"
DBNAME="w2d1_guard_$TOKEN"

# وضعان: (١) محلي — بيبني قاعدة من السكافولد والترحيلات والتجهيز. (٢) في الـCI —
# `W2D1_INACTIVE_DB` بييجي من البوابة اللي بنت القاعدة وطبّقت التجهيز، والسكربت
# بيقيس عليها بس، وكل الفحوص جوه معاملة بترجع (rollback)، فمفيش أثر بعد التشغيل.
if [ -n "${W2D1_INACTIVE_DB:-}" ]; then
  DB="$W2D1_INACTIVE_DB"
  HAVE=$(psql "$DB" -X -q -tA -c "select count(*) from public.user_tenants where user_id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002')" 2>&1)
  if [ "$HAVE" != "2" ]; then
    echo "::error::W2-D1 guard: التجهيز مش مطبَّق على القاعدة المعلنة (مستخدمين متوقعين = 2 · موجود = $HAVE)"
    exit 2
  fi
  echo "MODE=attached-db"
else
  [ -f "$SCAFFOLD" ] || { echo "::error::W2-D1 guard: ملف السكافولد مش موجود: $SCAFFOLD"; exit 2; }
  psql -q -c "create database \"$DBNAME\"" || { echo "::error::W2-D1 guard: مش قادر أعمل القاعدة"; exit 2; }
  trap 'psql -q -c "drop database if exists \"'"$DBNAME"'\"" >/dev/null 2>&1' EXIT
fi

if [ -z "${W2D1_INACTIVE_DB:-}" ]; then
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f "$SCAFFOLD" >/dev/null 2>&1 || { echo "::error::W2-D1 guard: السكافولد فشل"; exit 2; }
# التجهيز بيتحقق إنه شغال على قاعدة هو اللي عملها (تعليق القاعدة + جدول التوكن).
psql -q -d "$DBNAME" -c "do \$\$ begin execute format('comment on database %I is %L', current_database(), 'W2D1-FIXTURE-TARGET:$TOKEN'); end \$\$" || exit 2
psql -q -d "$DBNAME" -c "create table public.w2d1_run_target(token text primary key, created_at timestamptz not null default now())" -c "insert into public.w2d1_run_target(token) values ('$TOKEN')" || exit 2

for f in $(ls supabase/migrations/*.sql | sort); do
  sed -E 's/^[[:space:]]*CREATE EXTENSION IF NOT EXISTS pg_cron.*$/-- pg_cron skipped/' "$f" \
    | psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f - >/tmp/w2d1-guard-mig.out 2>&1 \
    || { echo "::error::W2-D1 guard: ترحيل فشل: $f"; grep -i error /tmp/w2d1-guard-mig.out | head -3; exit 2; }
done
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -v fixture_target="$DBNAME" -v fixture_token="$TOKEN" \
  -f scripts/w2d1-fixture.sql >/tmp/w2d1-guard-fixture.out 2>&1 \
  || { echo "::error::W2-D1 guard: التجهيز فشل"; tail -3 /tmp/w2d1-guard-fixture.out; exit 2; }

DB="${W2D1_INACTIVE_DB:-postgres://postgres@/$DBNAME?host=${PGHOST:-/tmp}&port=${PGPORT:-5432}}"
fi
TA=11111111-1111-1111-1111-111111111111
ADMIN=aaaaaaaa-0000-0000-0000-000000000001   # admin في الشركة أ، عنده invoices.approve
SALES=aaaaaaaa-0000-0000-0000-000000000002   # sales في الشركة أ، مالوش invoices.approve
BADMIN=bbbbbbbb-0000-0000-0000-000000000001  # admin في الشركة ب
INV=44444444-0000-0000-0000-0000000000b1

mk() { printf "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('%s','%s','pending','pending','%s',10,10,'88888888-0000-0000-0000-000000000001',now());" "$1" "$2" "$TA"; }
expect() { # label expected actual
  if [ "$2" = "$3" ]; then
    echo "PASS  $1"
  else
    echo "FAIL  $1  متوقع $2 · جه $3"
    FAILS=$((FAILS+1))
  fi
}

# S1) حساب موقوف بينادي اللوحة ⇒ مرفوض من الخادم (ACCOUNT_INACTIVE).
OUT=$(printf "begin;\nupdate public.profiles set is_active=false where id='%s';\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nselect public.get_dashboard_overview()::text;\nrollback;\n" "$ADMIN" "$ADMIN" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "S1 حساب موقوف: اللوحة مرفوضة من الخادم" 'ACCOUNT_INACTIVE' "$(printf '%s' "$OUT" | grep -o 'ACCOUNT_INACTIVE' | head -1)"

# S2) نفس الحساب على `get_current_tenant()` ⇒ نفس الرفض (المصدر واحد).
OUT=$(printf "begin;\nupdate public.profiles set is_active=false where id='%s';\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nselect public.get_current_tenant();\nrollback;\n" "$ADMIN" "$ADMIN" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "S2 حساب موقوف: get_current_tenant مرفوضة" 'ACCOUNT_INACTIVE' "$(printf '%s' "$OUT" | grep -o 'ACCOUNT_INACTIVE' | head -1)"

# S3) ضبط موجب: نفس الحساب نشط ⇒ اللوحة بترجع رد.
OUT=$(printf "begin;\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nselect public.get_dashboard_overview()::text;\nrollback;\n" "$ADMIN" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "S3 نفس الحساب نشط: اللوحة بترجع رد" 'ok' "$(printf '%s' "$OUT" | grep -q 'margin_state' && echo ok || echo "no-payload: $(printf '%s' "$OUT" | head -c 120)")"

# S4) الحساب الموقوف ما بيشوفش بيانات شركته حتى على مسار مباشر للجدول.
OUT=$(printf "begin;\nupdate public.profiles set is_active=false where id='%s';\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nselect 'ROWS=' || count(*) from public.invoices;\nrollback;\n" "$ADMIN" "$ADMIN" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "S4 حساب موقوف: قراءة الفواتير صفر صفوف أو رفض" 'blocked' "$(printf '%s' "$OUT" | grep -qE 'ACCOUNT_INACTIVE|ROWS=0' && echo blocked || echo "leak: $(printf '%s' "$OUT" | head -c 120)")"

echo "== النتيجة: $((4-FAILS)) نجح · $FAILS فشل من 4 =="
[ "$FAILS" -eq 0 ]
