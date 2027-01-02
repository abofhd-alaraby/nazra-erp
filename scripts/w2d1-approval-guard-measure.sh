#!/usr/bin/env bash
# ============================================================================
# W2-D1 · قياس مستقل لضابط الاعتماد (`require_invoice_approve_permission`)
# ----------------------------------------------------------------------------
# (مراجعة الشريك على #101) تركيبة الاستبعاد كانت بتغطي الحالة المقصودة، بس دورة
# حياة التهيئة (إدخال بند ثم اعتماد) مختلفة عن المسار الموثق للتطبيق، فما كانتش
# بتثبت إن **ضابط الاعتماد نفسه** اشتغل. السكربت ده بيقيس الضابط لوحده.
#
# بيبني قاعدة جديدة من الترحيلات + التجهيز، وبيقيس سبع حالات، ويفشل صريح لو أي
# حالة طلعت على غير المتوقع. مفيش كتابة على أي قاعدة منشورة: القاعدة بتتعمل هنا.
#
# الاستخدام: bash scripts/w2d1-approval-guard-measure.sh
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
# `W2D1_GUARD_DB` بييجي من البوابة اللي بنت القاعدة وطبّقت التجهيز، والسكربت
# بيقيس عليها بس، وكل الفحوص جوه معاملة بترجع (rollback)، فمفيش أثر بعد التشغيل.
if [ -n "${W2D1_GUARD_DB:-}" ]; then
  DB="$W2D1_GUARD_DB"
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

if [ -z "${W2D1_GUARD_DB:-}" ]; then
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

DB="${W2D1_GUARD_DB:-postgres://postgres@/$DBNAME?host=${PGHOST:-/tmp}&port=${PGPORT:-5432}}"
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

# ١) بلا هوية، والدور postgres (RLS متخطية) ⇒ الضابط نفسه لازم يرفض.
OUT=$(printf "begin;\n%s\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nrollback;\n" "$(mk "$INV" G1)" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G1 اعتماد بلا هوية مرفوض (فرع الهوية)" 'denied' "$(printf '%s' "$OUT" | grep -q 'APPROVAL_PERMISSION_REQUIRED.*بلا هوية' && echo denied || echo "allowed: $(printf '%s' "$OUT" | head -c 120)")"

# ٢) بلا هوية، والدور authenticated (RLS مطبقة) ⇒ الصف مش ظاهر، فصفر صفوف مش اعتماد.
OUT=$(printf "begin;\n%s\nset local role authenticated;\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nselect 'ROWS=' || count(*) from public.invoices where id='%s' and approval_status='approved';\nrollback;\n" "$(mk "$INV" G2)" "$INV" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G2 بلا هوية على دور المستخدم: صفر صفوف (RLS قبل الضابط)" 'ROWS=0' "$(printf '%s' "$OUT" | grep -o 'ROWS=[0-9]*' | head -1)"

# ٣) مستخدم نشط مالوش الصلاحية ⇒ مرفوض برسالة الصلاحية.
OUT=$(printf "begin;\n%s\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nrollback;\n" "$(mk "$INV" G3)" "$SALES" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G3 اعتماد بلا صلاحية invoices.approve مرفوض" 'denied' "$(printf '%s' "$OUT" | grep -q 'APPROVAL_PERMISSION_REQUIRED.*صلاحية' && echo denied || echo "allowed: $(printf '%s' "$OUT" | head -c 120)")"

# ٤) نفس المستخدم بيدخل فاتورة بحالة معتمدة على طول ⇒ مرفوض (تريجر الإدخال).
OUT=$(printf "begin;\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\ninsert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('%s','G4','pending','approved','%s',10,10,'88888888-0000-0000-0000-000000000001',now());\nrollback;\n" "$SALES" "44444444-0000-0000-0000-0000000000b2" "$TA" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G4 إدخال بحالة معتمدة على طول مرفوض" 'denied' "$(printf '%s' "$OUT" | grep -q 'APPROVAL_PERMISSION_REQUIRED' && echo denied || echo "allowed: $(printf '%s' "$OUT" | head -c 120)")"

# ٥) المسار الموثق: صاحب الصلاحية بيعتمد ⇒ الاعتماد بينزل.
OUT=$(printf "begin;\n%s\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nselect 'ROWS=' || count(*) from public.invoices where id='%s' and approval_status='approved';\nrollback;\n" "$(mk "$INV" G5)" "$ADMIN" "$INV" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G5 صاحب الصلاحية بيعتمد (المسار الموثق)" 'ROWS=1' "$(printf '%s' "$OUT" | grep -o 'ROWS=[0-9]*' | head -1)"

# ٦) معتمدة ⇒ معتمدة لمستخدم بلا صلاحية: مسموح (مفيش تصعيد)، والاعتماد بيفضل.
OUT=$(printf "begin;\n%s\nselect set_config('request.jwt.claim.sub','%s',true);\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nupdate public.invoices set approval_status='approved' where id='%s';\nselect 'ROWS=' || count(*) from public.invoices where id='%s' and approval_status='approved';\nrollback;\n" "$(mk "$INV" G6)" "$ADMIN" "$INV" "$SALES" "$INV" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G6 معتمدة ← معتمدة بلا صلاحية: مسموح (مفيش تصعيد)" 'ROWS=1' "$(printf '%s' "$OUT" | grep -o 'ROWS=[0-9]*' | head -1)"

# ٧) admin شركة تانية ⇒ الصف مش في نطاقه: صفر صفوف، ومفيش اعتماد عبر الشركات.
OUT=$(printf "begin;\n%s\nselect set_config('request.jwt.claim.sub','%s',true);\nset local role authenticated;\nupdate public.invoices set approval_status='approved', status='approved' where id='%s';\nselect 'ROWS=' || count(*) from public.invoices where id='%s' and approval_status='approved';\nrollback;\n" "$(mk "$INV" G7)" "$BADMIN" "$INV" "$INV" | psql "$DB" -X -q -tA -v ON_ERROR_STOP=0 -f - 2>&1)
expect "G7 admin شركة تانية ما بيعتمدش فاتورة الشركة أ" 'ROWS=0' "$(printf '%s' "$OUT" | grep -o 'ROWS=[0-9]*' | head -1)"

echo "== النتيجة: $((7-FAILS)) نجح · $FAILS فشل من 7 =="
[ "$FAILS" -eq 0 ]
