#!/usr/bin/env bash
# target_guard_pg.test.sh — إثبات مستقل إن الرفض بيحصل قبل أي أثر، على قاعدة حقيقية.
#
# مش اختبار على الحالة السليمة: الاختبار بيكسر الوجهة (يبعت وجهة غلط) وبعدين بيسأل
# القاعدة نفسها: هل حصل أي كتابة؟ الإجابة لازم تكون «لأ» — مش «طبعًا لأ لأن رسالة
# الخطأ ظهرت».
#
# بيبني كلستر Postgres حقيقي على 5432 (الرانر بيثبت 5432 عمدًا، من غير pooler)،
# بيطبّق ترحيلات migration_log + هوية الوجهة، وبيحط جدول canary وصف نسخة احتياطية
# (بوابة D-422 محتاجة واحد؛ من غيره الرانر بيرفض قبل ما يوصل للتنفيذ — وده اللي
# حصل في أول تشغيل على CI، والسبب كان في الاختبار مش في الحاجز).
#
# الحالات:
#   M1/M2/M3  صيغة host على قاعدة مش مسجّلة · بالقناع وبلا قناع · وعنوان غلط
#   A         ref غلط              -> 4 · صفر أثر
#   B         مفيش وجهة معلنة      -> 4 · صفر أثر
#   C         صيغة host على مسجّلة -> 4 · صفر أثر
#   D         ref صح               -> 0 · بينفذ · السجل بيسجل وجهة القاعدة بلا قناع
#   E         المتصل بيحاول يكتب وجهة -> التريجر بيغلب
#   F         apply_package.sh لوحده -> نفس البوابات
#
# التشغيل: bash scripts/deploy/tests/target_guard_pg.test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)

# PG_BIN_DIR: مسار باينري سيرفر جاهز (مفيد محليًا أو على صورة مش فيها السيرفر).
BIN="${PG_BIN_DIR:-}"
[ -n "$BIN" ] || BIN=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | tail -1)
[ -n "$BIN" ] || BIN=$(dirname "$(command -v initdb || true)")
[ -x "$BIN/initdb" ] || { echo "SKIP/FAIL: مفيش initdb — الاختبار محتاج Postgres محلي"; exit 2; }

TMP=$(mktemp -d); PORT=5432
# run_package.sh بيثبت 5432 عمدًا. بورت مشغول = نتيجة تستاهل وقفة، مش حاجة نلف حوالينها.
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
# العميل ممكن يكون من باكدج تانية (باينري السيرفر الجاهز مش بيجيب psql معاه).
if [ -x "$BIN/psql" ]; then PSQL=$BIN/psql; else PSQL=$(command -v psql || true); fi
[ -n "$PSQL" ] || { echo "SKIP/FAIL: مفيش psql عميل"; exit 2; }
q() { "$PSQL" -X -At -q -v ON_ERROR_STOP=1 "$@"; }

q -c "create role service_role; create role anon; create role authenticated;" || exit 2
for m in 20261228165000_migration_log 20261229012000_migration_log_grants 20261231120000_deployment_identity; do
  q -f "$ROOT/supabase/migrations/$m.sql" >/dev/null || { echo "FAIL: الترحيل $m مش بيبني"; exit 2; }
done
# بديل الجدول الحقيقي backup_runs: الأعمدة اللي بوابة D-422 بتقراها بس.
q -c "create table public.backup_runs(status text, size_bytes bigint, sha256 text, location text, kind text, finished_at timestamptz);" >/dev/null
refresh_backup() { q -c "update public.backup_runs set status='ok', size_bytes=1024, sha256=repeat('a',64), location='drive:/test', kind='full', finished_at=now();" >/dev/null; }
q -c "insert into public.backup_runs(status,size_bytes,sha256,location,kind,finished_at) values ('ok',1024,repeat('a',64),'drive:/test','full',now());" >/dev/null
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

cat > "$TMP/pkg.sql" <<'SQL'
insert into public.canary select coalesce(max(id),0)+1 from public.canary;
create table if not exists public.canary_two(id int);
SQL
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)
# حزمة تانية بنفس المعنى وبصمة مختلفة: صف السجل فريد على (filename, file_sha256)،
# فحزمة D لازم تبقى غير حزمة M1/M2 عشان صفها يتكتب في حالة الوجهة الصح.
{ cat "$TMP/pkg.sql"; echo '-- d'; } > "$TMP/pkgD.sql"
SHA_D=$(sha256sum "$TMP/pkgD.sql" | cut -d' ' -f1)

fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع '$3' وطلع '$2'"; fail=1; fi; }

echo "== M1. قاعدة مش مسجّلة · host:127.0.0.1:$PORT (بلا قناع)"
refresh_backup
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.1:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"

echo "== M2. نفس القاعدة · host:127.0.0.1/32:$PORT (بقناع) — القناع مش جزء من الهوية"
refresh_backup
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.1/32:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"

echo "== M3. عنوان غلط على قاعدة مش مسجّلة"
BEFORE_SIG=$(sig); BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.2:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"

# تسجيل الهوية مرة واحدة (زي register_target.sh)، وhost_marker من السيرفر بلا قناع
q -c "insert into public.deployment_identity (project_ref, environment, host_marker, registered_at, registered_by)
      values ('testref','copy', host(inet_server_addr())||':'||inet_server_port(), now(), 'test')" >/dev/null
check "host_marker بلا قناع" "$(q -c 'select host_marker from public.deployment_identity')" "127.0.0.1:$PORT"

check "صف M1 اتكتب UNREGISTERED (بصراحة قبل التسجيل)" "$(q -c "select target_ref from public.migration_log where filename='pkg'")" "UNREGISTERED"

echo "== A. وجهة غلط (المقصود ref:otherref، القاعدة testref)"
BEFORE_SIG=$(sig); BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'REFUSED (target)' && echo "  PASS رفض الوجهة (مش رفض تاني)" || { echo "  FAIL الرفض مش من بوابة الوجهة:"; echo "$OUT" | head -3; fail=1; }
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"

echo "== B. مفيش NAZRA_EXPECTED_TARGET"
BEFORE_ROWS=$(rows)
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== C. صيغة host على قاعدة مسجّلة"
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.1:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo "== D. وجهة صح (ref:testref) — التنفيذ بيعدي، والسجل بيسجل وجهة القاعدة"
refresh_backup
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref APPLY=1 bash "$RUN" "$TMP/pkgD.sql" "$SHA_D" 2>&1); RC=$?
check "exit code" "$RC" "0"
[ "$RC" = "0" ] || echo "$OUT" | tail -5
check "صف السجل" "$(q -c "select count(*) from public.migration_log where filename='pkgD'")" "1"
check "target_ref في السجل" "$(q -c "select target_ref from public.migration_log where filename='pkgD'")" "testref"
check "target_host في السجل" "$(q -c "select target_host from public.migration_log where filename='pkgD'")" "127.0.0.1:$PORT"
check "target_host بلا قناع" "$(q -c "select (target_host like '%/%')::text from public.migration_log where filename='pkgD'")" "false"
check "environment في السجل" "$(q -c "select environment from public.migration_log where filename='pkgD'")" "copy"

echo "== E. المتصل بيحاول يكتب الوجهة بنفسه — التريجر بيغلب"
q -c "insert into public.migration_log (filename,file_sha256,file_lines,environment,target_ref,target_host)
      values ('__lie__', repeat('1',64), 1, 'published', 'live-ref', '9.9.9.9:5432')" >/dev/null
check "target_ref اتغيّر" "$(q -c "select target_ref from public.migration_log where filename='__lie__'")" "testref"
check "target_host اتغيّر" "$(q -c "select target_host from public.migration_log where filename='__lie__'")" "127.0.0.1:$PORT"
check "environment اتحسب" "$(q -c "select environment from public.migration_log where filename='__lie__'")" "copy"

echo "== F. الباب القديم apply_package.sh — نفس البوابات"
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
check "صفر أثر" "$(rows)" "$BEFORE_ROWS"

echo
if [ "$fail" -eq 0 ]; then echo "RESULT: PASS — الرفض قبل الأثر مُثبت على قاعدة حقيقية"; else echo "RESULT: FAIL"; fi
exit $fail
