#!/usr/bin/env bash
# build_local.sh — بناء قاعدة كاملة من ملفات الميجريشنز، بترتيبها، مع سجل تنفيذ.
#
#   ./scripts/deploy/build_local.sh [اسم-القاعدة] [مجلد-الميجريشنز]
#
# ليه موجود: `supabase db reset` / `db push` مابيكتبوش صف في migration_log، فقاعدة
# مبنية من الريبو بتفضل بلا مصدر ولا وقت ولا دور لأي DDL. السكربت ده بيمشي
# الملفات واحد واحد بترتيب الاسم، وبيسجّل كل ملف في migration_log ببصمته وعدد
# سطوره، وبيعمل backfill للملفات اللي اتنفذت قبل ما الجدول يتعمل — عشان بعد
# بناء كامل يبقى كل ملف له صف واحد بالظبط.
#
# كل ملف في معاملة لوحده (زي ما البانل بيعمل)، والفشل ما بيوقفش البناء: بيتسجل
# وبيتكمل، عشان تقرير الفشل يطلع كامل مش أول ملف بس.
#
# ⚠️ محلي فقط. مابيلمسش أي قاعدة مستضافة: بيشتغل على cluster محلي على سوكت.
set -uo pipefail
DB=${1:-nazra_build}
MIG=${2:-$(cd "$(dirname "$0")/../.." && pwd)/supabase/migrations}
HERE=$(cd "$(dirname "$0")" && pwd)
DATADIR=${PGDATA_LOCAL:-/tmp/nazra-pg}
SOCK=$DATADIR
LOG=${BUILD_LOG:-/tmp/build-$DB.log}

command -v psql >/dev/null || { echo "FAIL: psql مش موجود"; exit 2; }
: "${PGHOST:?لازم PGHOST على السوكت المحلي (مثال: -h /tmp/nazra-pg) — مفيش اتصال بقاعدة مستضافة من هنا}"
PGPORT=${PGPORT:-5432}
PSQL="psql -X -q -h $SOCK -U ${PGUSER:-postgres}"

$PSQL -d postgres -Atc 'select 1' >/dev/null 2>&1 || { echo "FAIL: مفيش cluster محلي على $SOCK"; exit 4; }

$PSQL -d postgres -c "drop database if exists $DB" -c "create database $DB" || exit 1
$PSQL -d $DB -v ON_ERROR_STOP=1 -f "$HERE/local_supabase_env.sql" >/tmp/env.out 2>&1 \
  || { echo "FAIL: بيئة البناء فشلت"; tail -20 /tmp/env.out; exit 1; }

: > "$LOG"
ok=0; fail=0; failed=(); backfilled=0
for f in $(ls "$MIG"/*.sql | sort); do
  b=$(basename "$f" .sql)
  if $PSQL -d $DB --single-transaction -v ON_ERROR_STOP=1 -f "$f" >/tmp/f.out 2>&1; then
    ok=$((ok+1))
    if [ "$($PSQL -d $DB -Atc "select to_regclass('public.migration_log') is not null")" = "t" ]; then
      sha=$(sha256sum "$f" | cut -d' ' -f1); lines=$(wc -l < "$f")
      if [ "$backfilled" = "0" ]; then
        for g in $(ls "$MIG"/*.sql | sort); do
          [ "$g" = "$f" ] && break
          gb=$(basename "$g" .sql)
          $PSQL -d $DB -Atc "insert into public.migration_log (filename,file_sha256,file_lines,environment,touched_objects,note) values ('$gb','$(sha256sum "$g" | cut -d' ' -f1)',$(wc -l < "$g"),'copy','{}','build_local.sh backfill: applied before migration_log existed') on conflict do nothing" >/dev/null 2>&1
        done
        backfilled=1
      fi
      $PSQL -d $DB -Atc "insert into public.migration_log (filename,file_sha256,file_lines,environment,touched_objects,note) values ('$b','$sha',$lines,'copy','{}','build_local.sh: applied in order') on conflict do nothing" >/dev/null 2>&1
    fi
  else
    fail=$((fail+1)); failed+=("$b")
    { echo "=== FAIL $b"; grep -E "ERROR|FATAL|DETAIL|CONTEXT" /tmp/f.out | head -6; } >> "$LOG"
  fi
done
echo "BUILD $DB: ok=$ok fail=$fail"
[ ${#failed[@]} -gt 0 ] && { echo "FAILED FILES:"; printf '  %s\n' "${failed[@]}"; echo "LOG: $LOG"; }
exit 0
