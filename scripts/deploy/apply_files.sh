#!/usr/bin/env bash
# apply_files.sh — الدفع من الملفات، بلا هارنس.
#
# الفكرة: السجل لازم يكون ناتج التنفيذ، مش ناتج السكربت اللي بينادي التنفيذ.
# فكل ملف بيسجّل نفسه في مكانين:
#
#   public.migration_log         صف واحد لكل ملف، قبل التنفيذ — الليدجر الرسمي.
#   public.migration_apply_phase صف before قبل التنفيذ وصف after بعده.
#
# ملف بيقع في النص بيسيب صف before بدون after، والاسكربت بيقف عنده. ملف لسه
# ما اتفتحش مش بيسيب ولا صف — عشان «لسه ما اشتغلتش» تبقى مختلفة عن «اشتغلت
# وفشلت»، ودي الفرق اللي السجل الحالي مش قادر يقوله.
#
# الاستخدام: apply_files.sh <db> <migrations_dir> [published|copy]
set -uo pipefail

DB=${1:?db}
DIR=${2:?migrations dir}
ENVN=${3:-copy}

PG=${PG:-/home/sandbox/.local/lib/python3.10/site-packages/pgserver/pginstall/bin}
SOCK=${PGSOCK:-/tmp/pgdata2}
PSQL="$PG/psql -X -q -h $SOCK -U postgres -d $DB"

log() { $PSQL -Atc "$1" >/dev/null || { echo "LOG FAILED: $2"; exit 3; }; }

# ٠) السجل لازم يكون موجود قبل أول ملف.
$PSQL -v ON_ERROR_STOP=1 -f "$(dirname "$0")/bootstrap_log.sql" >/tmp/apply-bootstrap.log 2>&1 \
  || { echo "BOOTSTRAP FAILED"; tail -5 /tmp/apply-bootstrap.log; exit 2; }

applied=0
failed=""

for f in $(ls "$DIR"/*.sql 2>/dev/null | sort); do
  b=$(basename "$f")
  sha=$(sha256sum "$f" | cut -d' ' -f1)
  lines=$(wc -l < "$f")

  # ١) الليدجر + طور «قبل» — الاتنين قبل أي تنفيذ فعلي.
  log "insert into public.migration_log (filename,file_sha256,file_lines,environment,note)
       values ('$b','$sha',$lines,'$ENVN','apply_files.sh')
       on conflict (filename,file_sha256) do nothing" "$b/ledger"
  log "insert into public.migration_apply_phase (filename,file_sha256,phase,environment)
       values ('$b','$sha','before','$ENVN')" "$b/before"

  # ٢) التنفيذ.
  if ! $PSQL -v ON_ERROR_STOP=1 -f "$f" >"/tmp/apply-$b.log" 2>&1; then
    failed="$b"
    echo "FAILED: $b"
    tail -3 "/tmp/apply-$b.log"
    break
  fi

  # ٣) طور «بعد» — بيتكتب بعد النجاح بس.
  log "insert into public.migration_apply_phase (filename,file_sha256,phase,environment)
       values ('$b','$sha','after','$ENVN')" "$b/after"
  applied=$((applied+1))
done

total=$(ls "$DIR"/*.sql 2>/dev/null | wc -l)
rows=$($PSQL -Atc "select count(*) from public.migration_log")
extra=$((rows-total))
extranames=$($PSQL -Atc "select string_agg(filename,', ' order by filename) from public.migration_log l where not exists (select 1 from (select 1) x) and l.note is distinct from 'apply_files.sh'" 2>/dev/null)
ph=$($PSQL -Atc "select count(*) from public.migration_apply_phase")
phb=$($PSQL -Atc "select count(*) from public.migration_apply_phase where phase='before'")
pha=$($PSQL -Atc "select count(*) from public.migration_apply_phase where phase='after'")
echo "APPLIED=$applied · FILES=$total · ROWS=$rows · EXTRA=$extra${extranames:+ ($extranames)} · PHASE_ROWS=$ph (before=$phb after=$pha) · FAILED=${failed:-none}"

[ -n "$failed" ] && exit 1
[ "$applied" -eq "$total" ] || exit 1
exit 0
