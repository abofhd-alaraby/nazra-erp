#!/usr/bin/env bash
# register_target.sh — تسجيل هوية القاعدة مرة واحدة: «القاعدة دي هي مين».
#
#   NAZRA_EXPECTED_TARGET=host:<host>:<port> ./register_target.sh \
#       --ref <project_ref> --environment published|copy --confirm <project_ref>
#
# ده الأمر الإداري الوحيد اللي بيكتب صف الهوية. مش بيعمل أي حاجة تانية، ومش
# بيمس أي جدول غيره. بيسأل القاعدة هي متصلة بمين قبل ما يكتب، وبيطلب --confirm
# مطابق للـref (حماية من غلطة كتابة بتحوّل قاعدة محلية لمنشورة أو العكس).
#
# بعد التسجيل: البوابة (target_guard.sh) بترفض أي تنفيذ على القاعدة دي إلا بـ
# NAZRA_EXPECTED_TARGET=ref:<project_ref> مطابق.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REF=""; ENVN=""; CONFIRM=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ref) REF="${2:-}"; shift 2 ;;
    --environment) ENVN="${2:-}"; shift 2 ;;
    --confirm) CONFIRM="${2:-}"; shift 2 ;;
    *) echo "FAIL: وسيط مش معروف: $1"; exit 2 ;;
  esac
done
[ -n "$REF" ] || { echo "FAIL: --ref مطلوب"; exit 2; }
[ -n "$ENVN" ] || { echo "FAIL: --environment مطلوب (published|copy)"; exit 2; }
case "$ENVN" in published|copy) : ;; *) echo "FAIL: --environment لازم published أو copy"; exit 2 ;; esac
[ "$CONFIRM" = "$REF" ] || { echo "FAIL: --confirm لازم يطابق --ref بالحرف (حماية من غلطة كتابة)"; exit 2; }

. "$HERE/../conn.sh" 2>/dev/null || true
export PGPORT=5432
PSQL=${PSQL_BIN:-/usr/bin/psql}
[ -n "${PGHOST:-}" ] || { echo "REFUSED: PGHOST فاضي"; exit 4; }
. "$HERE/target_guard.sh"
target_guard_assert   # نفس بوابة الوجهة: مفيش كتابة على قاعدة مش عارفها

echo "هتتسجل الهوية:"
echo "  ref         : $REF"
echo "  environment : $ENVN"
echo "  host (من السيرفر) : $TG_ADDR:$TG_PORT"
$PSQL -X -At -q -v ON_ERROR_STOP=1 -c "
insert into public.deployment_identity (singleton, project_ref, environment, host_marker, registered_at, registered_by, note)
values (true, '$REF', '$ENVN', '$TG_ADDR:$TG_PORT', now(), session_user, 'register_target.sh')
on conflict (singleton) do update
  set project_ref = excluded.project_ref,
      environment = excluded.environment,
      host_marker = excluded.host_marker,
      registered_at = excluded.registered_at,
      registered_by = excluded.registered_by,
      note = excluded.note" >/dev/null || { echo "FAIL: الكتابة فشلت"; exit 3; }
echo "RESULT: OK — القاعدة دلوقتي بتقول إنها ref:$REF ($ENVN)."
echo "  من هنا ورايح: NAZRA_EXPECTED_TARGET=ref:$REF"
