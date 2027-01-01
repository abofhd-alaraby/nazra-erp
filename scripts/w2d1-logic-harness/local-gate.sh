#!/usr/bin/env bash
# بوابة W2-D1 كاملة على Postgres محمول — بلا Docker وبلا Supabase CLI.
# اللي بيعمله: قاعدة **جديدة باسم توكن التشغيل** → شيمة أساس (supabase_scaffold.sql) →
# كل الترحيلات ما عدا ترحيل الحزمة → التجهيز → بصمة → ترحيل الحزمة → بصمة →
# الاختبارات → تراجع → بصمة.
# الشرط: بعد التراجع صفر فرق في البصمة، وجدول اللقطة مش موجود.
#
# (مراجعة 101) الهدف بيتعمل في التشغيل ده: اسم القاعدة `w2d1_<التوكن>`، والتوكن
# بيتولّد هنا. مفيش `drop database` — لو قاعدة بالاسم ده موجودة، التشغيل مش جديد
# والسكربت بيرفض بدل ما يمسح حاجة. وحارس التجهيز بيشترط نفس الاسم + علامة بالتوكن.
#
# **مش بديل عن CI على Supabase** (PG15+ · Storage · Realtime · Cron): الشيمة هنا مكتوبة
# بالإيد، فأي حاجة بتعتمد على منصة Supabase مش مغطّية.
set -uo pipefail
PGDIR=${PGDIR:-/tmp/pg17}; PORT=${PORT:-55433}
export PGHOST=/tmp PGPORT=$PORT PGUSER=postgres
W2D1_TOKEN=${W2D1_TOKEN:-"$(date -u +%Y%m%dT%H%M%S)-$RANDOM"}
DBNAME=${DBNAME:-w2d1_$W2D1_TOKEN}
if psql -X -tAc "select 1 from pg_database where datname = '$DBNAME'" | grep -q 1; then
  echo "REFUSED: القاعدة $DBNAME موجودة بالفعل — التشغيل مش جديد، ومش هلمس قاعدة موجودة"; exit 1
fi
psql -q -c "create database \"$DBNAME\"" || exit 1
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f "$(dirname "$0")/supabase_scaffold.sql" || exit 1
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -c "do \$\$ begin execute format('comment on database %I is %L', current_database(), 'W2D1-FIXTURE-TARGET:' || '$W2D1_TOKEN'); end \$\$" || exit 1
ANCHOR=$(ls supabase/migrations | grep '_w2_d1_dashboard_tenant_scope.sql$' | head -1)
for f in $(ls supabase/migrations/*.sql | sort); do
  case "$f" in *"$ANCHOR") continue;; esac
  if ! sed -E 's/^[[:space:]]*CREATE EXTENSION IF NOT EXISTS pg_cron.*$/-- pg_cron skipped/' "$f" | psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f - >/tmp/mig.out 2>&1; then
    echo "BUILD FAILED: $(basename "$f")"; grep -iE 'ERROR:' /tmp/mig.out | head -2; exit 1; fi
done
echo "build: OK ($DBNAME)"
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -v fixture_target="$DBNAME" -v fixture_token="$W2D1_TOKEN" -f scripts/w2d1-fixture.sql >/tmp/fix.out 2>&1 || { echo "FIXTURE FAILED"; grep -i ERROR /tmp/fix.out|head -2; exit 1; }
DB="postgres://postgres@/$DBNAME?host=/tmp&port=$PORT"
psql -d "$DBNAME" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/before.txt
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f "supabase/migrations/$ANCHOR" >/tmp/d1.out 2>&1 || { echo "D1 FAILED"; grep -i ERROR /tmp/d1.out|head -3; exit 1; }
psql -d "$DBNAME" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/after.txt
DB="$DB" bash scripts/w2d1-tests.sh
psql -q -d "$DBNAME" -v ON_ERROR_STOP=1 -f "supabase/rollbacks/${ANCHOR%.sql}.rollback.sql" >/tmp/rb.out 2>&1 || { echo "ROLLBACK FAILED"; grep -i ERROR /tmp/rb.out|head -3; exit 1; }
psql -d "$DBNAME" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/rb.txt
diff /tmp/before.txt /tmp/rb.txt > /tmp/residue.txt || { echo "RESIDUE:"; head -10 /tmp/residue.txt; exit 1; }
[ "$(psql -d "$DBNAME" -tAc "select coalesce(to_regclass('private.w2d1_definition_snapshot')::text,'NULL')")" = "NULL" ] && echo "rollback: صفر أثر · اللقطة اتشالت" || { echo "SNAPSHOT LEFT"; exit 1; }
