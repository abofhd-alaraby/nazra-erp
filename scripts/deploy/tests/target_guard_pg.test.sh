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
# التسلسل مش بيتأثر بالتراجع: قيمته بتثبت إن محاولة كتابة وصلت الجدول حتى لو
# الصف اترجع. عدّ الصفوف لوحده مش بيثبت «صفر أثر» (العدّاد بيتقدّم) — دي الطبقة التانية.
q -c "create sequence public.canary_seq; create table public.canary(id int primary key default nextval('public.canary_seq')); insert into public.canary default values;" >/dev/null
seqval() { "$PSQL" -X -At -c "select last_value from public.canary_seq"; }

# نفس البصمة اللي الرانر بيقيس بيها (ملف واحد للاتنين، مفيش نسختين تختلفوا).
sig() {
  local v
  v=$("$PSQL" -X -At -f "$ROOT/scripts/deploy/catalog_signature.sql")
  # البصمة لازم تكون md5 واحد. لو طلعت نص تاني (رسالة psql مثلًا) المقارنة فاضية.
  case "$v" in
    *[!0-9a-f]*|'') echo "SIG_INVALID:$v" ;;
    *) [ ${#v} -eq 32 ] && printf '%s' "$v" || echo "SIG_INVALID:$v" ;;
  esac
}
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

printf 'insert into public.canary default values;\n' > "$TMP/pkg.sql"
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)
printf 'insert into public.canary default values;\n-- b\n' > "$TMP/pkgB.sql"
SHA_B=$(sha256sum "$TMP/pkgB.sql" | cut -d' ' -f1)
printf 'insert into public.canary default values;\ninsert into public.no_such_table values (1);\n' > "$TMP/pkgBad.sql"
SHA_BAD=$(sha256sum "$TMP/pkgBad.sql" | cut -d' ' -f1)

fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع '$3' وطلع '$2'"; fail=1; fi; }

check "شكل البصمة" "$(case "$(sig)" in SIG_INVALID*) echo bad;; *) echo ok;; esac)" "ok"

echo "== D. قاعدة مش مسجّلة — رفض (حالة معروفة، مش 'مش قادر أتحقق')"
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'مش مسجّلة' && echo "  PASS رسالة 'مش مسجّلة'" || { echo "  FAIL رسالة غلط"; echo "$OUT" | head -3; fail=1; }
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "صفر محاولة كتابة (تسلسل)" "$(seqval)" "$BEFORE_SEQ"

echo "== التسجيل (register_target.sh) — الفعل الإنساني الوحيد برّه البوابة"
OUT=$(bash "$REG" --ref testref0000000000000 --environment copy --confirm testref0000000000000 2>&1); RC=$?
check "exit code" "$RC" "0"
check "host_marker بلا قناع" "$(q -c 'select host_marker from public.deployment_identity')" "127.0.0.1:$PORT"

echo "== A. ref غلط"
BEFORE_SIG=$(sig); BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'REFUSED (target)' && echo "  PASS رفض الوجهة" || { echo "  FAIL رفض تاني"; fail=1; }
check "canary|migration_log" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج" "$(sig)" "$BEFORE_SIG"
check "صفر محاولة كتابة (تسلسل)" "$(seqval)" "$BEFORE_SEQ"

echo "== B. مفيش وجهة معلنة"
BEFORE_SIG=$(sig)
BEFORE_SEQ=$(seqval)
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"

echo "== C. صيغة host — مش اعتماد"
BEFORE_SIG=$(sig)
BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET="host:127.0.0.1:$PORT" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "صفر محاولة كتابة (تسلسل)" "$(seqval)" "$BEFORE_SEQ"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"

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

echo "== F. حزمة بتفشل — رجوع، وصفر صف (والتسلسل بيثبت إن المحاولة وصلت)"
refresh_backup
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgBad.sql" "$SHA_BAD" 2>&1); RC=$?
check "exit code" "$RC" "3"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "مفيش صف للحزمة الفاشلة" "$(q -c "select count(*) from public.migration_log where file_sha256='$SHA_BAD'")" "0"
check "التسلسل زاد (محاولة وصلت واترجرعت)" "$([ "$(seqval)" -gt "$BEFORE_SEQ" ] && echo yes || echo no)" "yes"

echo "== G. نمط دوال مطلوب ومفيش دالة مطابقة — رفض البصمة (12)، رجوع كامل"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" '^no_such_function$' 2>&1); RC=$?
check "exit code" "$RC" "12"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"

echo "== O2. تشغيل جاف سليم على قاعدة حقيقية — نجاح، وصفر صف، وإثبات المحاولة"
refresh_backup
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "0"
[ "$RC" = "0" ] || echo "$OUT" | tail -8
check "مفيش صف اتكتب" "$(rows)" "$BEFORE_ROWS"
check "التسلسل زاد (الحزمة اتنفذت واترجرعت)" "$([ "$(seqval)" -gt "$BEFORE_SEQ" ] && echo yes || echo no)" "yes"
echo "$OUT" | grep -q 'DRY RUN: rolled back' && echo "  PASS تقرير تشغيل جاف" || { echo "  FAIL مفيش تقرير"; echo "$OUT" | tail -5; fail=1; }

echo "== O3. تأكيد الهوية جوه المعاملة — الحالات الأربعة، مباشرة"
ASSERT="$TMP/repo/scripts/deploy/target_assert.sql"
run_assert() { sed "s|__EXPECTED__|$1|" "$ASSERT" | "$PSQL" -X -At -q -v ON_ERROR_STOP=1 -f - 2>&1 | grep -oE 'TARGET_[A-Z_]+' | head -1; }
q -c "update public.deployment_identity set project_ref='otherref000000000000'" >/dev/null
check "عدم تطابق" "$(run_assert ref:testref0000000000000)" "TARGET_MISMATCH"
q -c "update public.deployment_identity set project_ref=null" >/dev/null
check "صف غير مقروء" "$(run_assert ref:testref0000000000000)" "TARGET_UNVERIFIABLE"
q -c "update public.deployment_identity set project_ref='testref0000000000000', host_marker=null" >/dev/null
check "علامة ناقصة" "$(run_assert ref:testref0000000000000)" "TARGET_MARKER_MISSING"
q -c "update public.deployment_identity set host_marker=host(inet_server_addr())||':'||inet_server_port()" >/dev/null
q -c "delete from public.deployment_identity" >/dev/null 2>&1 || true
q -c "alter table public.deployment_identity disable trigger all" >/dev/null 2>&1 || true
q -c "delete from public.deployment_identity" >/dev/null 2>&1 || true
q -c "alter table public.deployment_identity enable trigger all" >/dev/null 2>&1 || true
check "مش مسجّلة" "$(run_assert ref:testref0000000000000)" "TARGET_UNREGISTERED"
q -c "insert into public.deployment_identity (project_ref, environment, host_marker, registered_at, registered_by) values ('testref0000000000000','copy', host(inet_server_addr())||':'||inet_server_port(), now(), 'test')" >/dev/null
check "بعد الإرجاع: الحالة سليمة" "$(run_assert ref:testref0000000000000)" ""

echo "== N. إعادة تنفيذ حزمة متطبقة — رفض (5) ورجعت الصفوف"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "5"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "لسه صف واحد" "$(q -c "select count(*) from public.migration_log where file_sha256='$SHA'")" "1"

echo "== O. dry run لحزمة هتفشل — بيفشل، ومفيش أثر"
refresh_backup
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 bash "$RUN" "$TMP/pkgBad.sql" "$SHA_BAD" 2>&1); RC=$?
check "exit code" "$RC" "3"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"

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

echo "== J. الهوية اتحركت (host_marker مختلف) — رفض وجهة (4)، العلامة مؤثرة"
refresh_backup
q -c "update public.deployment_identity set host_marker='10.9.9.9:5432'" >/dev/null
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'TARGET_MOVED' && echo "  PASS TARGET_MOVED من جوه المعاملة" || { echo "  FAIL مفيش TARGET_MOVED"; echo "$OUT" | head -4; fail=1; }
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
q -c "update public.deployment_identity set host_marker='127.0.0.1:$PORT'" >/dev/null

echo "== R. علامة العنوان ناقصة — رفض وجهة (4)، مش تخطي"
refresh_backup
q -c "update public.deployment_identity set host_marker = null" >/dev/null
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'TARGET_MARKER_MISSING' && echo "  PASS TARGET_MARKER_MISSING" || { echo "  FAIL مفيش رفض"; echo "$OUT" | head -4; fail=1; }
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"

echo "== S. تغيير هوية قائمة — لازم --replace"
OUT=$(bash "$REG" --ref otherref000000000000 --environment copy --confirm otherref000000000000 2>&1); RC=$?
check "exit code (بلا replace)" "$RC" "2"
OUT=$(bash "$REG" --ref otherref000000000000 --environment copy --confirm otherref000000000000 --replace testref0000000000000 2>&1); RC=$?
check "exit code (مع replace)" "$RC" "0"
check "الهوية اتغيرت" "$(q -c 'select project_ref from public.deployment_identity')" "otherref000000000000"
q -c "update public.deployment_identity set project_ref='testref0000000000000', host_marker=host(inet_server_addr())||':'||inet_server_port()" >/dev/null

echo "== U. صف هوية موجود ومش مقروء — 6 (مش «مش مسجّلة»)"
q -c "update public.deployment_identity set project_ref = null" >/dev/null
BEFORE_SEQ=$(seqval)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "6"
check "صفر محاولة كتابة" "$(seqval)" "$BEFORE_SEQ"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"
q -c "update public.deployment_identity set project_ref='testref0000000000000'" >/dev/null

echo "== Y. حماية السجل مش قائمة — النجاح مايتقالش"
refresh_backup
q -c "alter table public.migration_log disable trigger migration_log_no_delete" >/dev/null
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code" "$RC" "7"
echo "$OUT" | grep -q 'AUDIT PROTECTION MISSING' && echo "  PASS رسالة صريحة" || { echo "  FAIL مفيش رسالة"; fail=1; }
q -c "alter table public.migration_log enable trigger migration_log_no_delete" >/dev/null

echo "== Z. قاعدة أخدت الرقم القديم — الترحيل الجديد بيرقّيها"
q -c "create database upgrade_path" >/dev/null 2>&1 || true
PU() { "$PSQL" -X -At -q -v ON_ERROR_STOP=1 -d upgrade_path "$@"; }
PU -c "create role if not exists service_role" >/dev/null 2>&1 || true
PU -f "$ROOT/supabase/migrations/20261228165000_migration_log.sql" >/dev/null
# الشكل القديم للترحيل: نفس الملف بدون attempt_id وبـ::text بدل host()
sed -e '/attempt_id/d' -e 's/host(inet_server_addr())/inet_server_addr()::text/' \
    "$ROOT/supabase/migrations/20261231123000_deployment_identity.sql" > "$TMP/old_identity.sql"
PU -f "$TMP/old_identity.sql" >/dev/null || { echo "  FAIL الشكل القديم ما اتبناش"; fail=1; }
check "قبل الترقية: مفيش attempt_id" "$(PU -c "select count(*) from information_schema.columns where table_name='migration_log' and column_name='attempt_id'")" "0"
PU -f "$ROOT/supabase/migrations/20261231123000_deployment_identity.sql" >/dev/null || { echo "  FAIL الترقية فشلت"; fail=1; }
check "بعد الترقية: attempt_id موجود" "$(PU -c "select count(*) from information_schema.columns where table_name='migration_log' and column_name='attempt_id'")" "1"
check "الفهرس الفريد موجود" "$(PU -c "select count(*) from pg_indexes where tablename='migration_log' and indexname='migration_log_attempt_id_key'")" "1"
check "الدالة بقت host() بلا قناع" "$(PU -c "select (pg_get_functiondef('public.deployment_target_host()'::regprocedure) like '%host(inet_server_addr())%')::text")" "true"

echo "== AA8. مصفوفة ٤×٣ لكل خلية قيمة متوقعة (مش مجموع)، والهوية بقيمتها"
echo "  الأدوار: anon · authenticated · service_role · postgres — أربعة مختارة في كلستر الاختبار، مش جرد كل أدوار البيئة."
for role in anon authenticated service_role postgres; do
  for fn in deployment_target_ref deployment_target_host deployment_environment; do
    case "$role" in postgres|service_role) exp="true" ;; *) exp="false" ;; esac
    act=$(q -c "select has_function_privilege('$role','public.$fn()','EXECUTE')::text")
    check "خلية $role × $fn" "$act" "$exp"
  done
done
echo "  ملاحظة: postgres=true من الملكية (proowner)؛ service_role=true من منح صريح في ACL — مش من العضوية."
check "anon/authenticated مش أعضاء في postgres أو service_role" "$(q -c "select count(*) from (values ('anon'),('authenticated')) r(n) where pg_has_role(r.n,'postgres','MEMBER') or pg_has_role(r.n,'service_role','MEMBER')")" "0"
check "aclexplode: مفيش EXECUTE لـPUBLIC" "$(q -c "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where n.nspname='public' and p.proname in ('deployment_target_ref','deployment_target_host','deployment_environment') and a.grantee=0 and a.privilege_type='EXECUTE'")" "0"
check "مفيش دالة بـproacl فاضي (يعني مفيش افتراضي)" "$(q -c "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('deployment_target_ref','deployment_target_host','deployment_environment') and p.proacl is null")" "0"
# أربع أدلة مستقلة، كل واحد بدليله: الملكية · العضوية · المنح الصريحة · الصلاحية الفعلية
check "الملكية: الدوال التلاتة مملوكة لـpostgres (public، بالتوقيع)" "$(q -c "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('deployment_target_ref','deployment_target_host','deployment_environment') and p.proowner='postgres'::regrole")" "3"
check "التوقيعات المقاسة" "$(q -c "select string_agg(p.oid::regprocedure::text, ',' order by p.oid::regprocedure::text) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'deployment_%'")" "deployment_environment(),deployment_target_host(),deployment_target_ref()"
check "service_role مش عضو في postgres (المنحة صريحة مش موروثة)" "$(q -c "select pg_has_role('service_role','postgres','MEMBER')::text")" "false"
check "المنح الصريحة: EXECUTE لـpostgres وservice_role بس" "$(q -c "select coalesce(string_agg(distinct case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end, ',' order by case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end),'-') from pg_proc p join pg_namespace n on n.oid=p.pronamespace, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where n.nspname='public' and p.proname in ('deployment_target_ref','deployment_target_host','deployment_environment') and a.privilege_type='EXECUTE'")" "postgres,service_role"
# القيمة نفسها، مش مجرد نجاح النداء
check "قيمة الهوية من المالك = المسجلة" "$(q -c 'select public.deployment_target_ref()')" "testref0000000000000"
check "صف الهوية موجود فعلًا" "$(q -c 'select count(*) from public.deployment_identity')" "1"
OUTA=$(q -c "set role anon; select public.deployment_target_ref();" 2>&1); RCA=$?
check "anon: النداء الفعلي مرفوض" "$([ "$RCA" -ne 0 ] && echo denied || echo allowed)" "denied"
OUTS=$(q -c "set role service_role; select public.deployment_target_ref();" 2>&1); RCS=$?
check "service_role: النداء ناجح" "$RCS" "0"
# التصنيف المقاس: الصف موجود، والمنحة موجودة، والنتيجة UNREGISTERED لأن RLS مابتقراش.
# ده تصنيف للحالة — مش توسيع صلاحية عشان الاختبار يعدّي.
check "service_role: UNREADABLE رغم وجود الصف (RLS) — الحالتين متفرقتين" "$(printf '%s' "$OUTS" | tail -1)" "UNREADABLE"

echo "== AA2. حزمة بتغيّر صف الهوية في نص المعاملة — سطر السجل مش مطابق للوجهة المعتمدة"
# الاختبار اللي قبله (S) خلّى الهوية otherref — نرجّعها testref قبل الحالة دي.
refresh_backup
OUT=$(bash "$REG" --ref testref0000000000000 --environment copy --confirm testref0000000000000 --replace otherref000000000000 2>&1); RC=$?
check "رجوع الهوية لـtestref" "$RC" "0"
printf 'insert into public.canary default values;\nupdate public.deployment_identity set project_ref = %s;\n' "'otherref000000000000'" > "$TMP/pkgMoveTarget.sql"
SHA_MT=$(sha256sum "$TMP/pkgMoveTarget.sql" | cut -d' ' -f1)
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval); BEFORE_SIG=$(sig)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgMoveTarget.sql" "$SHA_MT" 2>&1); RC=$?
check "exit code" "$RC" "10"
echo "$OUT" | grep -q 'TARGET_LOG_MISMATCH' && echo "  PASS الرسالة بتقول الوجهة" || { echo "  FAIL رسالة غلط"; echo "$OUT" | head -5; fail=1; }
check "صفر صف (canary|migration_log)" "$(rows)" "$BEFORE_ROWS"
check "صف الهوية رجع زي ما كان" "$(q -c 'select project_ref from public.deployment_identity')" "testref0000000000000"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"
check "محاولة الكتابة وصلت (تسلسل)" "$([ "$(seqval)" -gt "$BEFORE_SEQ" ] && echo yes || echo no)" "yes"

refresh_backup
echo "== AA4. سطر سجل مزوّر من جوه الحزمة — رفض قبل التثبيت (13)، ومفيش أثر"
printf 'insert into public.canary default values;\ninsert into public.migration_log (filename, file_sha256, file_lines, touched_objects, attempt_id, note) values (%s, repeat(%s,64), 1, %s, %s, %s);\n' \
  "'forged'" "'b'" "'{}'" "'forged-attempt'" "'forged row, no execution'" > "$TMP/pkgForged.sql"
SHA_FG=$(sha256sum "$TMP/pkgForged.sql" | cut -d' ' -f1)
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval); BEFORE_SIG=$(sig)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgForged.sql" "$SHA_FG" 2>&1); RC=$?
check "exit code" "$RC" "13"
echo "$OUT" | grep -q 'TARGET_LOG_INTEGRITY' && echo "  PASS الرسالة بتقول سلامة السجل" || { echo "  FAIL رسالة غلط"; echo "$OUT" | head -5; fail=1; }
check "صفر صف (canary|migration_log)" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"
check "محاولة الكتابة وصلت (تسلسل)" "$([ "$(seqval)" -gt "$BEFORE_SEQ" ] && echo yes || echo no)" "yes"

refresh_backup
echo "== AA5. COMMIT وسط جسم الحزمة — القاعدة بترفض جوه EXECUTE، وصفر صف وقع قبل الرفض"
printf 'insert into public.canary default values;\ncommit;\ninsert into public.canary default values;\n' > "$TMP/pkgCommit.sql"
SHA_CM=$(sha256sum "$TMP/pkgCommit.sql" | cut -d' ' -f1)
BEFORE_ROWS=$(rows); BEFORE_SEQ=$(seqval); BEFORE_SIG=$(sig)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgCommit.sql" "$SHA_CM" 2>&1); RC=$?
check "exit code" "$RC" "14"
echo "$OUT" | grep -q 'transaction commands' && echo "  PASS الرفض من محرّك القاعدة" || { echo "  FAIL مفيش رفض المحرّك"; echo "$OUT" | head -6; fail=1; }
check "صفر صف (canary|migration_log)" "$(rows)" "$BEFORE_ROWS"
check "بصمة الكتالوج (واسعة)" "$(sig)" "$BEFORE_SIG"
# الإدراج الأول اتنفذ فعلًا وبعدين اترجع: التسلسل زاد. يعني الرفض حصل قبل الالتزام.
check "الإدراج الأول وصل واترجع (تسلسل)" "$([ "$(seqval)" -gt "$BEFORE_SEQ" ] && echo yes || echo no)" "yes"

refresh_backup
echo "== AA6. التصنيف على SQLSTATE مش على نص الرسالة: 0A000 بصياغة مختلفة لسه 14"
printf "do \$\$ begin raise sqlstate '0A000' using message = 'wording changed by the provider';\nend \$\$;\n" > "$TMP/pkgState.sql"
SHA_ST=$(sha256sum "$TMP/pkgState.sql" | cut -d' ' -f1)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgState.sql" "$SHA_ST" 2>&1); RC=$?
check "exit code" "$RC" "14"
echo "$OUT" | grep -q 'REFUSED (transaction command in package)' && echo "  PASS التصنيف بالـSQLSTATE مش بالنص" || { echo "  FAIL اتكأ على النص"; echo "$OUT" | head -4; fail=1; }

refresh_backup
echo "== AA3. توقيع الدالة الكامل في البصمة: دالتين بنفس الاسم وتوقيعين مختلفين"
q -c "create or replace function public.overload_probe(a integer) returns integer language sql as 'select a';" >/dev/null
q -c "create or replace function public.overload_probe(a text) returns text language sql as 'select a';" >/dev/null
printf 'select 1;\n' > "$TMP/pkgOver.sql"
SHA_OV=$(sha256sum "$TMP/pkgOver.sql" | cut -d' ' -f1)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgOver.sql" "$SHA_OV" '^overload_probe$' 2>&1); RC=$?
check "exit code (توقيعين)" "$RC" "0"
SIGS=$(q -c "select note from public.migration_log where filename='pkgOver' order by applied_at desc limit 1" | grep -o 'SIG_overload_probe[(][^)]*[)]=' | sort -u | tr '\n' ' ')
check "التوقيعين مختلفين في البصمة" "$SIGS" "SIG_overload_probe(a integer)= SIG_overload_probe(a text)= "

echo "== I. الباب القديم apply_package.sh — نفس البوابات"
BEFORE_ROWS=$(rows)
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 bash "$APPLY" "$TMP/pkgB.sql" "$SHA_B" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
check "رجعت الصفوف" "$(rows)" "$BEFORE_ROWS"

echo "== AA7. السلسلة الكاملة: ترحيل → رانر → تراجع → رانر تاني (آخر الاختبار: بيهدّ السكيما)"
BEFORE_ROW=$(q -c "select target_ref||'|'||target_host||'|'||environment||'|'||attempt_id from public.migration_log order by applied_at, filename limit 1")
BEFORE_N=$(q -c "select count(*) from public.migration_log")
q -f "$ROOT/supabase/rollbacks/20261231123000_deployment_identity_rollback.sql" >/dev/null 2>&1; RB=$?
check "التراجع اشتغل" "$RB" "0"
check "عدد الصفوف ما اتغيّرش" "$(q -c "select count(*) from public.migration_log")" "$BEFORE_N"
LEG=$(q -c "select string_agg(column_name||':'||data_type, ' ' order by column_name) from information_schema.columns where table_name='migration_log' and column_name like 'legacy_%'")
echo "  أعمدة legacy: $LEG"
check "عدد أعمدة legacy" "$(q -c "select count(*) from information_schema.columns where table_name='migration_log' and column_name like 'legacy_%'")" "3"
AFTER_ROW=$(q -c "select legacy_target_ref||'|'||legacy_target_host||'|'||environment||'|'||legacy_attempt_id from public.migration_log order by applied_at, filename limit 1")
check "قيم الهوية فضلت زي ما هي" "$AFTER_ROW" "$BEFORE_ROW"
refresh_backup   # نعدّي بوابة النسخة عشان نوصل للسبب الحقيقي
printf 'insert into public.canary default values;\n-- بعد التراجع\n' > "$TMP/pkgAfter.sql"
SHA_AF=$(sha256sum "$TMP/pkgAfter.sql" | cut -d' ' -f1)
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgAfter.sql" "$SHA_AF" 2>&1); RC=$?
echo "  الرانر بعد التراجع: exit=$RC"
echo "$OUT" | grep -Ei 'error|column|RESULT' | head -3 | sed 's/^/    /'
check "الرانر بعد التراجع: كود 16 (فشل + حالة سجل غير معروفة)" "$RC" "16"

echo
if [ "$fail" -eq 0 ]; then echo "RESULT: PASS — الرفض قبل التنفيذ مُثبت على قاعدة حقيقية"; else echo "RESULT: FAIL"; fi
exit $fail
