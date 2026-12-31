#!/usr/bin/env bash
# target_guard_pg.test.sh — إثبات الرفض قبل الأثر على قاعدة حقيقية.
#
# بيكسر الوجهة ويحط سؤال على القاعدة: هل حصل أي كتابة؟ مش «هل ظهرت رسالة خطأ».
# وبيتحقق كمان إن التنفيذ والسجل في معاملة واحدة، وإن كل حالة فشل ليها كودها.
#
# التشغيل: bash scripts/deploy/tests/target_guard_pg.test.sh
#          PG_BIN_DIR=/path/to/pg/bin bash ...   (باينري سيرفر جاهز)
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)

BIN="${PG_BIN_DIR:-}"
[ -n "$BIN" ] || BIN=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | tail -1)
[ -n "$BIN" ] || BIN=$(dirname "$(command -v initdb || true)")
[ -x "$BIN/initdb" ] || { echo "SKIP/FAIL: مفيش initdb — الاختبار محتاج Postgres محلي"; exit 2; }

TMP=$(mktemp -d); PORT=5432
if command -v ss >/dev/null && ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  echo "FAIL: البورت $PORT مشغول — الرانر بيثبت 5432، والاختبار مش هيلف حواليه"; exit 2
fi
cleanup() { [ -n "${PGDATA:-}" ] && "$BIN/pg_ctl" -D "$PGDATA" -m immediate stop >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT

export PGDATA=$TMP/data
mkdir -p "$TMP/sock"
"$BIN/initdb" -D "$PGDATA" -U postgres -A trust >/dev/null 2>&1 || { echo "FAIL: initdb"; exit 2; }
"$BIN/pg_ctl" -D "$PGDATA" -o "-p $PORT -k $TMP/sock -c listen_addresses=127.0.0.1" -l "$TMP/pg.log" -w start >/dev/null || { tail -20 "$TMP/pg.log"; exit 2; }

export PGHOST=127.0.0.1 PGPORT=$PORT PGUSER=postgres PGDATABASE=postgres PGPASSWORD=
if [ -x "$BIN/psql" ]; then PSQL=$BIN/psql; else PSQL=$(command -v psql || true); fi
[ -n "$PSQL" ] || { echo "SKIP/FAIL: مفيش psql عميل"; exit 2; }
q() { "$PSQL" -X -At -q -v ON_ERROR_STOP=1 "$@"; }

q -c "create role service_role; create role anon; create role authenticated;" || exit 2
for m in 20261228165000_migration_log 20261229012000_migration_log_grants 20261231123000_deployment_identity; do
  q -f "$ROOT/supabase/migrations/$m.sql" >/dev/null || { echo "FAIL: الترحيل $m مش بيبني"; exit 2; }
done
# بديل جدول backup_runs الحقيقي: الأعمدة اللي بوابة D-422 بتقراها بس.
q -c "create table public.backup_runs(status text, size_bytes bigint, sha256 text, location text, kind text, finished_at timestamptz);" >/dev/null
refresh_backup() { q -c "update public.backup_runs set status='ok', size_bytes=1024, sha256=repeat('a',64), location='drive:/test', kind='full', finished_at=now();" >/dev/null; }
q -c "insert into public.backup_runs values ('ok',1024,repeat('a',64),'drive:/test','full',now());" >/dev/null
q -c "create table public.canary(id int primary key); insert into public.canary values (1);" >/dev/null

sig() { "$PSQL" -X -At -c "select md5(string_agg(x,'|' order by x)) from (
  select 'R:'||relname||':'||relkind::text x from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  union all select 'A:'||relname||'.'||attname x from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and a.attnum>0 and not a.attisdropped
) s"; }
rows() { "$PSQL" -X -At -c "select (select count(*) from public.canary)||'|'||(select count(*) from public.migration_log)"; }

mkdir -p "$TMP/repo/scripts/deploy"
cp "$ROOT"/scripts/deploy/*.sh "$ROOT"/scripts/deploy/*.sql "$TMP/repo/scripts/deploy/"
cat > "$TMP/repo/scripts/conn.sh" <<CONN
export PGHOST=$PGHOST
export PGDATABASE=$PGDATABASE
export PGUSER=$PGUSER
export PGPASSWORD=
CONN
RUN="$TMP/repo/scripts/deploy/run_package.sh"
APPLY="$TMP/repo/scripts/deploy/apply_package.sh"
REG="$TMP/repo/scripts/deploy/register_target.sh"

printf 'insert into public.canary select coalesce(max(id),0)+1 from public.canary;\n' > "$TMP/pkg.sql"
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)
printf 'insert into public.canary select coalesce(max(id),0)+1 from public.canary;\n-- b\n' > "$TMP/pkgB.sql"
SHA_B=$(sha256sum "$TMP/pkgB.sql" | cut -d' ' -f1)
printf 'insert into public.canary values (999);\ninsert into public.no_such_table values (1);\n' > "$TMP/pkgBad.sql"
SHA_BAD=$(sha256sum "$TMP/pkgBad.sql" | cut -d' ' -f1)

fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع '$3' وطلع '$2'"; fail=1; fi; }

echo "== D. قاعدة مش مسجّلة — رفض (حالة معروفة، مش 'مش قادر أتحقق')"
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'مش مسجّلة' && echo "  PASS رسالة 'مش مسجّلة'" || { echo "  FAIL رسالة غلط"; echo "$OUT" | head -3; fail=1; }
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== التسجيل (register_target.sh) — الفعل الإنساني الوحيد برّه البوابة"
OUT=$(bash "$REG" --ref testref0000000000000 --environment copy --confirm testref0000000000000 2>&1); RC=$?
check "exit code" "$RC" "0"
check "host_marker بلا قناع" "$(q -c 'select host_marker from public.deployment_identity')" "127.0.0.1:$PORT"

echo "== A. ref غلط"
BEFORE_SIG=$(sig); BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'REFUSED (target)' && echo "  PASS رفض الوجهة" || { echo "  FAIL رفض تاني"; fail=1; }
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"

echo "== B. مفيش وجهة معلنة"
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== C. صيغة host — مش اعتماد"
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.1:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== E. وجهة صح — تنفيذ وسجل في معاملة واحدة"
refresh_backup
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
[ "$RC" = "0" ] || echo "$OUT" | tail -6
check "canary زاد" "$(q -c 'select count(*) from public.canary')" "2"
check "صف السجل" "$(q -c "select count(*) from public.migration_log where file_sha256='$SHA'")" "1"
check "target_ref" "$(q -c "select target_ref from public.migration_log where file_sha256='$SHA'")" "testref0000000000000"
check "target_host بلا قناع" "$(q -c "select target_host from public.migration_log where file_sha256='$SHA'")" "127.0.0.1:$PORT"
check "environment" "$(q -c "select environment from public.migration_log where file_sha256='$SHA'")" "copy"
check "attempt_id موجود" "$(q -c "select (attempt_id is not null)::text from public.migration_log where file_sha256='$SHA'")" "true"

echo "== F. حزمة بتفشل — رجوع، وصفر صف"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgBad.sql" "$SHA_BAD" 2>&1); RC=$?
check "exit code" "$RC" "3"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"
check "مفيش صف للحزمة الفاشلة" "$(q -c "select count(*) from public.migration_log where file_sha256='$SHA_BAD'")" "0"

echo "== G. نمط دوال مطلوب ومفيش دالة مطابقة — رجوع كامل، مش 'اتنفذ ومش مقاس'"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" '^no_such_function$' 2>&1); RC=$?
check "exit code" "$RC" "3"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== N. إعادة تنفيذ حزمة متطبقة — رفض (5) وصفر أثر"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "5"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"
check "لسه صف واحد" "$(q -c "select count(*) from public.migration_log where file_sha256='$SHA'")" "1"

echo "== O. dry run لحزمة هتفشل — بيفشل، ومفيش أثر"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 bash "$RUN" "$TMP/pkgBad.sql" "$SHA_BAD" 2>&1); RC=$?
check "exit code" "$RC" "3"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== P. حماية السجل بعد التنفيذ — التعديل والحذف والتفريغ لسه مرفوضين"
q -c "update public.migration_log set note='x'" >/dev/null 2>&1; check "update مرفوض" "$?" "1"
q -c "delete from public.migration_log" >/dev/null 2>&1; check "delete مرفوض" "$?" "1"
q -c "truncate public.migration_log" >/dev/null 2>&1; check "truncate مرفوض" "$?" "1"
check "الصفوف زي ما هي" "$(q -c 'select count(*) from public.migration_log')" "1"

echo "== H. المتصل بيبعت وجهة كدب — التريجر بيغلب"
q -c "insert into public.migration_log (filename,file_sha256,file_lines,environment,target_ref,target_host,attempt_id)
      values ('__lie__', repeat('1',64), 1, 'published', 'live-ref', '9.9.9.9:5432', 'lie-attempt')" >/dev/null
check "target_ref اتغيّر" "$(q -c "select target_ref from public.migration_log where filename='__lie__'")" "testref0000000000000"
check "target_host اتغيّر" "$(q -c "select target_host from public.migration_log where filename='__lie__'")" "127.0.0.1:$PORT"

echo "== J. الهوية اتحركت (host_marker مختلف) — رفض، العلامة مؤثرة"
refresh_backup
q -c "update public.deployment_identity set host_marker='10.9.9.9:5432'" >/dev/null
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "3"
echo "$OUT" | grep -q 'TARGET_MOVED' && echo "  PASS TARGET_MOVED من جوه المعاملة" || { echo "  FAIL مفيش TARGET_MOVED"; echo "$OUT" | head -4; fail=1; }
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"
q -c "update public.deployment_identity set host_marker='127.0.0.1:$PORT'" >/dev/null

echo "== I. الباب القديم apply_package.sh — نفس البوابات"
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 bash "$APPLY" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo
if [ "$fail" -eq 0 ]; then echo "RESULT: PASS — الرفض قبل الأثر مُثبت على قاعدة حقيقية"; else echo "RESULT: FAIL"; fi
exit $fail
