#!/usr/bin/env bash
# target_guard_pg.test.sh — إثبات مستقل إن الرفض بيحصل قبل أي أثر.
#
# مش اختبار على الحالة السليمة: الاختبار بيكسر الوجهة (يبعت الوجهة الغلط) وبعدين
# بيسأل القاعدة نفسها: هل حصل أي كتابة؟ الإجابة لازم تكون «لأ» — مش «طبعًا لأ
# لأن رسالة الخطأ ظهرت».
#
# بيبني كلستر Postgres حقيقي على 5432 (الرانر بيثبت 5432 عمدًا)، بيطبّق ترحيلات
# migration_log + هوية الوجهة، وبيحط صف canary. بعدين:
#   A. وجهة غلط      -> exit 4 · canary زي ما هو · مفيش جدول جديد · صفر صفوف سجل
#   B. مفيش وجهة     -> exit 4 · نفس الحالة
#   C. apply_package.sh لوحده -> نفس البوابات (بيمر على run_package.sh)
#   D. وجهة صح       -> بينفذ فعلاً (إثبات إن البوابة مش بترفض دايمًا) · الصف بيسجل
#                       الوجهة اللي القاعدة قالتها، ومحاولة كدب من المتصل بتتغلب
#
# التشغيل: bash scripts/deploy/tests/target_guard_pg.test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
[ -d "$ROOT/scripts/deploy" ] || ROOT=$(cd "$(dirname "$0")/../../.." && pwd)

BIN=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | tail -1)
[ -n "$BIN" ] || BIN=$(dirname "$(command -v initdb || true)")
[ -x "$BIN/initdb" ] || { echo "SKIP/FAIL: مفيش initdb — الاختبار محتاج Postgres محلي"; exit 2; }

TMP=$(mktemp -d); PORT=5432
# run_package.sh pins 5432 on purpose (no pooler), so the test cluster lives there.
# A busy port is a finding, not something to route around: fail and say so.
if (command -v ss >/dev/null && ss -ltn 2>/dev/null | grep -q ":$PORT ") || \
   (command -v netstat >/dev/null && netstat -ltn 2>/dev/null | grep -q ":$PORT "); then
  echo "FAIL: البورت $PORT مشغول — الرانر بيثبت 5432، والاختبار مش هيلف حواليه."
  exit 2
fi
cleanup() { [ -n "${PGDATA:-}" ] && "$BIN/pg_ctl" -D "$PGDATA" -m immediate stop >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT

export PGDATA=$TMP/data
mkdir -p "$TMP/sock"
"$BIN/initdb" -D "$PGDATA" -U postgres -A trust >/dev/null 2>&1 || { echo "FAIL: initdb"; exit 2; }
"$BIN/pg_ctl" -D "$PGDATA" -o "-p $PORT -k $TMP/sock -c listen_addresses=127.0.0.1" -l "$TMP/pg.log" -w start >/dev/null || { tail -20 "$TMP/pg.log"; exit 2; }

export PGHOST=127.0.0.1 PGPORT=$PORT PGUSER=postgres PGDATABASE=postgres PGPASSWORD=
PSQL=$BIN/psql
q() { "$PSQL" -X -At -q -v ON_ERROR_STOP=1 "$@"; }

q -c "create role service_role; create role anon; create role authenticated;" || exit 2
for m in 20261228165000_migration_log 20261229012000_migration_log_grants 20261231120000_deployment_identity; do
  q -f "$ROOT/supabase/migrations/$m.sql" >/dev/null || { echo "FAIL: الترحيل $m مش بيبني"; exit 2; }
done
q -c "insert into public.deployment_identity (project_ref, environment, host_marker, registered_at, registered_by)
      values ('testref','copy','127.0.0.1:$PORT', now(), 'test')" >/dev/null
q -c "create table public.canary(id int primary key); insert into public.canary values (1);" >/dev/null

# عدّاد أثر مستقل: بصمة كتالوج + محتوى + صفوف السجل
sig() { "$PSQL" -X -At -c "select md5(string_agg(x,'|' order by x)) from (
  select 'R:'||relname||':'||relkind::text x from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  union all select 'A:'||relname||'.'||attname x from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and a.attnum>0 and not a.attisdropped
) s"; }
rows() { "$PSQL" -X -At -c "select (select count(*) from public.canary)||'|'||(select count(*) from public.migration_log)"; }

# نسخة من سكربتات النشر في مجلد مؤقت، مع conn.sh محلي (conn.sh مش في الريبو)
mkdir -p "$TMP/repo/scripts/deploy"
cp "$ROOT"/scripts/deploy/*.sh "$ROOT"/scripts/deploy/*.sql "$TMP/repo/scripts/deploy/" 2>/dev/null || true
cat > "$TMP/repo/scripts/conn.sh" <<CONN
export PGHOST=$PGHOST
export PGDATABASE=$PGDATABASE
export PGUSER=$PGUSER
export PGPASSWORD=
CONN
RUN="$TMP/repo/scripts/deploy/run_package.sh"

cat > "$TMP/pkg.sql" <<'SQL'
insert into public.canary values (2);
create table public.canary_two(id int);
SQL
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)

fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع $3 وطلع $2"; fail=1; fi; }

BEFORE_SIG=$(sig); BEFORE_ROWS=$(rows)
echo "== A. وجهة غلط (المقصود ref:otherref، القاعدة testref) — APPLY=1"
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'REFUSED (target)' && echo "  PASS رسالة رفض صريحة" || { echo "  FAIL مفيش رفض"; fail=1; }
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"
check "canary_two مش موجود" "$(q -c "select to_regclass('public.canary_two') is null")" "t"
check "canary لسه صف واحد" "$(q -c 'select count(*) from public.canary')" "1"

echo "== B. مفيش NAZRA_EXPECTED_TARGET — APPLY=1"
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"

echo "== C. apply_package.sh لوحده (الباب القديم)"
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
OUT=$(env -u NAZRA_EXPECTED_TARGET bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" 2>&1); RC=$?
check "exit code (بلا هاش)" "$RC" "1"
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"

echo "== D. وجهة صح (ref:testref) — التنفيذ بيعدي، والسجل بيسجل وجهة القاعدة"
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
check "canary" "$(q -c 'select count(*) from public.canary')" "2"
check "canary_two موجود" "$(q -c "select to_regclass('public.canary_two') is not null")" "t"
check "صف السجل" "$(q -c "select count(*) from public.migration_log where filename='pkg'")" "1"
check "target_ref في السجل" "$(q -c "select target_ref from public.migration_log where filename='pkg'")" "testref"
check "target_host في السجل" "$(q -c "select target_host from public.migration_log where filename='pkg'")" "127.0.0.1:$PORT"
check "environment في السجل" "$(q -c "select environment from public.migration_log where filename='pkg'")" "copy"

echo "== E. المتصل بيحاول يكتب الوجهة بنفسه — التريجر بيغلب"
q -c "insert into public.migration_log (filename,file_sha256,file_lines,environment,target_ref,target_host)
      values ('__lie__', repeat('1',64), 1, 'published', 'live-ref', '9.9.9.9:5432')" >/dev/null
check "target_ref اتغيّر" "$(q -c "select target_ref from public.migration_log where filename='__lie__'")" "testref"
check "target_host اتغيّر" "$(q -c "select target_host from public.migration_log where filename='__lie__'")" "127.0.0.1:$PORT"
check "environment اتحسب" "$(q -c "select environment from public.migration_log where filename='__lie__'")" "copy"

echo
if [ "$fail" -eq 0 ]; then echo "RESULT: PASS — الرفض قبل الأثر مُثبت على قاعدة حقيقية"; else echo "RESULT: FAIL"; fi
exit $fail
