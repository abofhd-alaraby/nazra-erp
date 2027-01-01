#!/usr/bin/env bash
# register_target.sh — تسجيل هوية القاعدة مرة واحدة: «القاعدة دي هي مين».
#
#   ./register_target.sh --ref <project_ref> --environment published|copy --confirm <project_ref>
#
# ده مش تنفيذ حزمة، ومش بيمس أي جدول غير deployment_identity (سطر واحد). بيعرض
# القاعدة اللي متصل بيها (عنوان السيرفر والمنفذ والاسم) والحالة الحالية، وبيطلب
# --confirm مطابق للـref — الحماية من غلطة كتابة بتحوّل قاعدة محلية لمنشورة أو العكس.
#
# ليه مش بيعدي على target_guard.sh: البوابة بتقارن بهوية مسجّلة، والقاعدة دي لسه
# بتتسجل. الاعتماد هنا فعل إنساني: انت بتقرا العنوان وتأكد الـref بنفسك. وده كمان
# المسار الوحيد برّه البوابة — مذكور بالاسم في docs/deploy-target-guard.md.
#
# قاعدة جديدة تمامًا: جدول deployment_identity بيتعمل بالترحيل 20261231123000،
# والترحيل ده بيتطبق مرة واحدة خارج البوابة (psql مباشر) قبل أول تسجيل — لأن مفيش
# هوية تتقارن بيها لسه.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REF=""; ENVN=""; CONFIRM=""; REPLACE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ref) REF="${2:-}"; shift 2 ;;
    --environment) ENVN="${2:-}"; shift 2 ;;
    --confirm) CONFIRM="${2:-}"; shift 2 ;;
    --replace) REPLACE="${2:-}"; shift 2 ;;
    *) echo "FAIL: وسيط مش معروف: $1"; exit 2 ;;
  esac
done
[ -n "$REF" ] || { echo "FAIL: --ref مطلوب"; exit 2; }
[ -n "$ENVN" ] || { echo "FAIL: --environment مطلوب (published|copy)"; exit 2; }
case "$ENVN" in published|copy) : ;; *) echo "FAIL: --environment لازم published أو copy"; exit 2 ;; esac
[ "$CONFIRM" = "$REF" ] || { echo "FAIL: --confirm لازم يطابق --ref بالحرف"; exit 2; }
# شكل الـref: ٢٠ حرف لاتيني صغير أو رقم. التحقق قبل أي اتصال — القيمة دي بتوصل
# لاستعلام، وشكل ثابت بيمنع أي حقن قبل ما يبدأ.
case "$REF" in
  *[!a-z0-9]*|'') echo "FAIL: --ref لازم يكون حروف لاتينية صغيرة وأرقام بس ([a-z0-9]{20})"; exit 2 ;;
esac
[ "${#REF}" -eq 20 ] || { echo "FAIL: --ref لازم ٢٠ حرف بالظبط (المدخل ${#REF} حرف)"; exit 2; }

. "$HERE/../conn.sh" 2>/dev/null || true
export PGPORT=5432
PSQL=${PSQL_BIN:-/usr/bin/psql}
[ -n "${PGHOST:-}" ] || { echo "REFUSED: PGHOST فاضي"; exit 4; }

PROBE=$("$PSQL" -X -At -q -f "$HERE/target_identity.sql" 2>&1) || { echo "$PROBE"; echo "REFUSED: مش قادر أقرأ هوية القاعدة."; exit 6; }
[ "$(printf '%s\n' "$PROBE" | wc -l | tr -d ' ')" = "1" ] || { echo "$PROBE"; echo "REFUSED: مخرج الاستعلام مش سطر واحد."; exit 6; }
[ "$(printf '%s' "$PROBE" | awk -F'|' '{print NF}')" = "6" ] || { echo "$PROBE"; echo "REFUSED: شكل المخرج مش متوقع."; exit 6; }
CUR_REF=$(printf '%s' "$PROBE" | cut -d'|' -f1)
CUR_ENV=$(printf '%s' "$PROBE" | cut -d'|' -f2)
ADDR=$(printf '%s' "$PROBE" | cut -d'|' -f4)
PORT=$(printf '%s' "$PROBE" | cut -d'|' -f5)
DB=$(printf '%s' "$PROBE" | cut -d'|' -f6)

# «مش قادر أتحقق» ≠ «مش مسجّلة»: جدول الهوية نفسه مش موجود = الترحيل لسه ما اتطبقش.
if [ "$CUR_REF" = "NO_IDENTITY_TABLE" ]; then
  echo "REFUSED (identity unverifiable): مفيش جدول deployment_identity على القاعدة دي."
  echo "  طبّق الترحيل 20261231123000 الأول (مرة واحدة، بـpsql مباشر — مفيش هوية تتقارن بيها لسه)."
  exit 6
fi
# تغيير هوية قائمة فعل واعٍ: لازم --replace يطابق الهوية الحالية بالحرف.
if [ "$CUR_REF" != "UNREGISTERED" ] && [ "$CUR_REF" != "$REF" ] && [ "$REPLACE" != "$CUR_REF" ]; then
  echo "REFUSED: القاعدة مسجّلة بالفعل ref:$CUR_REF، وانت بتسجل ref:$REF."
  echo "  لو ده مقصود: --replace $CUR_REF"
  exit 2
fi

echo "القاعدة اللي متصل بيها:"
echo "  db        : $DB  (تشخيص، مش جزء من الهوية)"
echo "  address   : $ADDR:$PORT  (علامة قدم، مش اعتماد)"
echo "  الحالة    : ref=$CUR_REF environment=$CUR_ENV"
echo "هتتسجل الهوية:"
echo "  ref         : $REF"
echo "  environment : $ENVN"
# استعلام مُعامَل: القيم بتمرر كمتغيّرات psql وبتتقتبس بـ:'x' — مفيش تحميل نصي
# لقيمة في SQL في الملف ده.
cat <<'SQL' | "$PSQL" -X -At -q -v ON_ERROR_STOP=1 -v ref="$REF" -v env="$ENVN" -v marker="$ADDR:$PORT" -f - >/dev/null || { echo "FAIL: الكتابة فشلت"; exit 3; }
insert into public.deployment_identity (singleton, project_ref, environment, host_marker, registered_at, registered_by, note)
values (true, :'ref', :'env', :'marker', now(), session_user, 'register_target.sh')
on conflict (singleton) do update
  set project_ref = excluded.project_ref,
      environment = excluded.environment,
      host_marker = excluded.host_marker,
      registered_at = excluded.registered_at,
      registered_by = excluded.registered_by,
      note = excluded.note;
SQL
echo "RESULT: OK — القاعدة دلوقتي بتقول إنها ref:$REF ($ENVN)."
echo "  من هنا ورايح: NAZRA_EXPECTED_TARGET=ref:$REF"
