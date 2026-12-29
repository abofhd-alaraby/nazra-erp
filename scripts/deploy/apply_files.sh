#!/usr/bin/env bash
# apply_files.sh — الدفع من الملفات، بلا هارنس.
#
# الفكرة: السجل لازم يكون ناتج التنفيذ، مش ناتج السكربت اللي بينادي التنفيذ.
# فكل ملف بيسجّل نفسه في مكانين:
#
#   public.migration_log         صف واحد لكل ملف، قبل التنفيذ — الليدجر الرسمي.
#   public.migration_apply_phase صف before قبل التنفيذ وصف after بعده.
#
# ملف بيقع في النص بيسيب صف before بدون after، والاسكريبت بيقف عنده. ملف لسه
# ما اتفتحش مش بيسيب ولا صف — عشان «لسه ما اشتغلتش» تبقى مختلفة عن «اشتغلت
# وفشلت»، ودي الفرق اللي السجل الحالي مش قادر يقوله.
#
# الاستخدام: apply_files.sh <migrations_dir> [published|copy]   ·   --help
#
# مش idempotent، وده مقصود: الملفات بتتبني من الصفر، فتشغيله مرتين على نفس
# القاعدة بيفشل على أول ملف بـ'relation already exists'. اللي عايز يعيد البناء
# يفرّغ المخطط الأول (drop schema public cascade; create schema public;) أو
# يستخدم قاعدة فاضية. الفشل هنا صح: رانر بيكمّل على قاعدة فيها نص الشغل هو
# اللي بيدّي ثقة مش مستحقة.
#
# الاتصال: من متغيرات البيئة بس — PGHOST · PGPORT · PGUSER · PGDATABASE
# (و PGPASSWORD لو القاعدة بتطلبها). مفيش مسار افتراضي مثبّت جوّه السكربت:
# الافتراضي اللي بيشتغل على صندوق واحد بيفشل بصمت على أي جهاز تاني، والفشل
# الصامت أسوأ من الرفض. لو أي واحد من الأربعة ناقص، السكربت بيرفض ويخرج بـ4.
set -uo pipefail

case "${1:-}" in
  -h|--help)
    sed -n '2,30p' "$0" | sed -e 's/^# \{0,1\}//'
    exit 0 ;;
esac

DIR=${1:?migrations dir}
ENVN=${2:-copy}

missing=""
for v in PGHOST PGPORT PGUSER PGDATABASE; do
  [ -n "${!v:-}" ] || missing="$missing $v"
done
if [ -n "$missing" ]; then
  echo "REFUSED: no database connection configured. Missing:$missing"
  echo "This script has no built-in host or socket on purpose: a default that works on one box fails silently on every other one. Set PGHOST, PGPORT, PGUSER and PGDATABASE."
  exit 4
fi

# مجلد من غير ملفات: مش «صفر ملف اتطبق»، ده نداء غلط. الرانر مكانش بيميّز،
# فـ`apply_files.sh ci1 supabase/migrations copy` (ترتيب قديم) طلع
# APPLIED=0 · FILES=0 · FAILED=none — «نجح» وهو ما عملش حاجة.
file_count=$(ls "$DIR"/*.sql 2>/dev/null | wc -l)
if [ "$file_count" -eq 0 ]; then
  echo "REFUSED: no .sql files found in $DIR — nothing to apply. Check the argument order: apply_files.sh <migrations_dir> [env]"
  exit 5
fi

PSQL="psql -X -q"

log() { $PSQL -Atc "$1" >/dev/null || { echo "LOG FAILED: $2"; exit 3; }; }

# ٠) السجل لازم يكون موجود قبل أول ملف.
$PSQL -v ON_ERROR_STOP=1 -f "$(dirname "$0")/bootstrap_log.sql" >/tmp/apply-bootstrap.log 2>&1 \
  || { echo "BOOTSTRAP FAILED"; tail -5 /tmp/apply-bootstrap.log; exit 2; }

applied=0
failed=""
files=()

# LC_ALL=C: الترتيب لازم يكون بايتات، مش لغة النظام. ملفين بنفس بادئة الوقت
# بيتبادلوا مكانهم لما LC_COLLATE يتغيّر، ونفس الملفات تتطبّق بترتيب مختلف على
# جهازين — والترتيب هو اللي بيحدد إذا كان ملف بيلاقي اللي قبله ولا لأ.
for f in $(ls "$DIR"/*.sql 2>/dev/null | LC_ALL=C sort); do
  b=$(basename "$f")
  files+=("$b")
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

# عدد الملفات من القرص، مش من اللوب: العدّ من ${#files[@]} بيحسب اللي اللوب
# وصله قبل ما يقف، فكان بيطبع FILES=286 على ٣٤٢ ملف — رقم باينه مطابق للواقع
# وهو مش قياس. اتقاس: الملف اللي وقف عنده هو رقم ٢٨٦ في الترتيب.
total=$(ls "$DIR"/*.sql 2>/dev/null | wc -l)
rows=$($PSQL -Atc "select count(*) from public.migration_log")

# الزايد = صف في الليدجر مالوش ملف في المجلد اللي بنطبّقه. رقم من غير أسماء مش
# قابل للتحقق، فبنجيب الأسماء نفسها.
extra=0
extranames=""
if [ "${#files[@]}" -gt 0 ]; then
  # Built as a literal list rather than a psql variable: psql does not interpolate
  # :'var' inside -c, and a failed query here would print an empty count and look
  # like "no extras".
  # التطبيع قبل المقارنة: بعض الميجريشنز بتكتب اسم الملف من غير `.sql`، والرانر
  # بيكتبه بالامتداد. مقارنة نصية خام بتطلّع فروق وهمية — نفس الملف بيتعد مرتين.
  inlist=$(printf '%s\n' "${files[@]}" | sed -e 's/\.sql$//' -e "s/'/''/g" -e "s/^/'/" -e "s/$/'/" | paste -sd, -)
  extranames=$($PSQL -At -c \
    "select coalesce(string_agg(filename, ', ' order by filename), '') from public.migration_log where regexp_replace(filename, '\\.sql\$', '') not in ($inlist)")
  extra=$($PSQL -At -c \
    "select count(*) from public.migration_log where regexp_replace(filename, '\\.sql\$', '') not in ($inlist)")
fi

# البيئة: الليدجر append-only بتريجر (before update بيرمي استثناء)، فمينفعش
# يتصلّح بـupdate. اللي بنعمله: بنكشف الصفوف اللي بيئتها مش بيئة التشغيل، وبنسمّيها.
# الأربعة المعروفين مسجّلين بالاسم: ملفات *_meta_command_removed بتكتب
# environment='published' جوّه أي بناء. أي اسم تاني = ميجريشن جديد بيكتب العمود
# بنفسه، وده يتوقف عليه.
known_env_offenders="20261228180000_h08_doc_guard 20261228181000_33_stock_guard 20261228183000_h15_quote_single_path 20261228205000_hdate_b_fix_journal_dates"
env_wrong=$($PSQL -Atc "select count(*) from public.migration_log where environment <> '$ENVN'")
env_wrong_names=$($PSQL -Atc "select coalesce(string_agg(filename, ', ' order by filename), '') from public.migration_log where environment <> '$ENVN'")
env_unexpected=""
for n in $(printf '%s' "$env_wrong_names" | tr ',' ' '); do
  nn=$(printf '%s' "$n" | sed 's/\.sql$//')
  case " $known_env_offenders " in
    *" $nn "*) ;;
    *) env_unexpected="$env_unexpected $nn" ;;
  esac
done

# التصحيح بيتضاف، مش بيتكتب فوق الصف: الليدجر append-only. صف تصحيح لكل صف
# بيئته غلط، والقيمتين والسبب مكتوبين. والصف الأصلي بيفضل مكانه.
env_corrections=0
if [ "$env_wrong" -gt 0 ]; then
  $PSQL -v ON_ERROR_STOP=1 -c "insert into public.migration_log_corrections
      (filename, recorded_environment, actual_environment, reason)
    select l.filename, l.environment, '$ENVN',
           'written by a *_meta_command_removed companion migration with a hard-coded environment; the ledger is append-only, so the row is corrected here rather than rewritten'
      from public.migration_log l
     where l.environment <> '$ENVN'
       and not exists (select 1 from public.migration_log_corrections c
                        where c.filename = l.filename
                          and c.actual_environment = '$ENVN')" >/dev/null \
    || { echo "CORRECTION WRITE FAILED"; exit 7; }
  env_corrections=$($PSQL -Atc "select count(*) from public.migration_log_corrections where actual_environment = '$ENVN'")
fi
uncorrected=$($PSQL -Atc "select coalesce(string_agg(l.filename, ', ' order by l.filename), '') from public.migration_log l
  where l.environment <> '$ENVN'
    and not exists (select 1 from public.migration_log_corrections c
                     where c.filename = l.filename and c.actual_environment = '$ENVN')")

ph=$($PSQL -Atc "select count(*) from public.migration_apply_phase")
phb=$($PSQL -Atc "select count(*) from public.migration_apply_phase where phase='before'")
pha=$($PSQL -Atc "select count(*) from public.migration_apply_phase where phase='after'")
echo "APPLIED=$applied · FILES=$total · ROWS=$rows · EXTRA=$extra${extranames:+ ($extranames)} · PHASE_ROWS=$ph (before=$phb after=$pha) · ENV_WRONG=$env_wrong${env_wrong_names:+ ($env_wrong_names)} · ENV_CORRECTIONS=$env_corrections · FAILED=${failed:-none}"

if [ -n "$uncorrected" ]; then
  echo "ENV_UNCORRECTED: $uncorrected — a ledger row's environment is wrong and no correction row records it."
  exit 6
fi

if [ -n "$env_unexpected" ]; then
  echo "ENV_UNEXPECTED:$env_unexpected — a migration wrote the environment column itself and is not one of the four known ones."
  exit 1
fi

[ -n "$failed" ] && exit 1
[ "$applied" -eq "$total" ] || exit 1
exit 0
