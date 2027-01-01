#!/usr/bin/env bash
# بوابة W2-D1 كاملة على Postgres محمول — بلا Docker وبلا Supabase CLI.
# اللي بيعمله: قاعدة فاضية → شيمة أساس (supabase_scaffold.sql) → كل الترحيلات ما عدا
# ترحيل الحزمة → التجهيز → بصمة → ترحيل الحزمة → بصمة → الاختبارات → تراجع → بصمة.
# الشرط: بعد التراجع صفر فرق في البصمة، وجدول اللقطة مش موجود.
# **مش بديل عن CI على Supabase** (PG15+ · Storage · Realtime · Cron): الشيمة هنا مكتوبة
# بالإيد، فأي حاجة بتعتمد على منصة Supabase مش مغطّية.
set -uo pipefail
PGDIR=${PGDIR:-/tmp/pg17}; PORT=${PORT:-55433}; DB=${DB:-gate}
export PGHOST=/tmp PGPORT=$PORT PGUSER=postgres
psql -q -c "drop database if exists $DB" && psql -q -c "create database $DB" || exit 1
psql -q -d "$DB" -v ON_ERROR_STOP=1 -f "$(dirname "$0")/supabase_scaffold.sql" || exit 1
# (مراجعة 101، البند ١) الهدف المؤقت بيتعلّم إيجابيًا قبل أي كتابة، **بتوكن التشغيل**:
# السكربت ده هو اللي بيبني القاعدة، فبيولّد توكن ويحطه في علامة القاعدة، ويسلّمه
# لنفس تشغيل التجهيز — فعلامة من تشغيل قديم مش بتعدّي.
W2D1_TOKEN="$$-$(date +%s)-${RANDOM}"
psql -q -d "$DB" -v ON_ERROR_STOP=1 -c "do \$\$ begin execute format('comment on database %I is %L', current_database(), 'W2D1-FIXTURE-TARGET:' || '$W2D1_TOKEN'); end \$\$" || exit 1
ANCHOR=$(ls supabase/migrations | grep '_w2_d1_dashboard_tenant_scope.sql$' | head -1)
for f in $(ls supabase/migrations/*.sql | sort); do
  case "$f" in *"$ANCHOR") continue;; esac
  if ! sed -E 's/^[[:space:]]*CREATE EXTENSION IF NOT EXISTS pg_cron.*$/-- pg_cron skipped/' "$f" | psql -q -d "$DB" -v ON_ERROR_STOP=1 -f - >/tmp/mig.out 2>&1; then
    echo "BUILD FAILED: $(basename "$f")"; grep -iE 'ERROR:' /tmp/mig.out | head -2; exit 1; fi
done
echo "build: OK"
psql -q -d "$DB" -v ON_ERROR_STOP=1 -v fixture_target="$DB" -v fixture_token="$W2D1_TOKEN" -f scripts/w2d1-fixture.sql >/tmp/fix.out 2>&1 || { echo "FIXTURE FAILED"; grep -i ERROR /tmp/fix.out|head -2; exit 1; }
psql -d "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/before.txt
psql -q -d "$DB" -v ON_ERROR_STOP=1 -f "supabase/migrations/$ANCHOR" >/tmp/d1.out 2>&1 || { echo "D1 FAILED"; grep -i ERROR /tmp/d1.out|head -3; exit 1; }
psql -d "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/after.txt
DB="postgres://postgres@/$DB?host=/tmp&port=$PORT" bash scripts/w2d1-tests.sh
psql -q -d "$DB" -v ON_ERROR_STOP=1 -f "supabase/rollbacks/${ANCHOR%.sql}.rollback.sql" >/tmp/rb.out 2>&1 || { echo "ROLLBACK FAILED"; grep -i ERROR /tmp/rb.out|head -3; exit 1; }
psql -d "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | sort > /tmp/rb.txt
diff /tmp/before.txt /tmp/rb.txt > /tmp/residue.txt || { echo "RESIDUE:"; head -10 /tmp/residue.txt; exit 1; }
[ "$(psql -d "$DB" -tAc "select coalesce(to_regclass('private.w2d1_definition_snapshot')::text,'NULL')")" = "NULL" ] && echo "rollback: صفر أثر · اللقطة اتشالت" || { echo "SNAPSHOT LEFT"; exit 1; }
