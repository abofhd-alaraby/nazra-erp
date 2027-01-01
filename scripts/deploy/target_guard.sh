#!/usr/bin/env bash
# target_guard.sh — بوابة الوجهة (رفض مبكر). تُقرأ من run_package.sh، مش سكربت لوحده.
#
# ليه موجودة: البوابة القديمة كانت بتسأل «فيه PGHOST؟» — وده مش سؤال. أي PGHOST غير
# فاضي كان بيعدّي، فالسكربت كان بيثبت إنه شايف عنوان، مش إنه على القاعدة اللي قاصدها.
#
# الاعتماد الوحيد المقبول: ref:<project_ref>. المضيف والمنفذ بيتطبعوا في رسالة الرفض
# كنشخيص — مش كاعتماد: عنوان زي 127.0.0.1 أو عنوان خاص جوه مزوّد سحابي مش بيميّز
# قاعدة عن قاعدة.
#
# البوابة دي رفض مبكر: بتمنع لمس قاعدة غلط أصلًا. الحكم النهائي على نفس الاتصال
# ونفس المعاملة اللي بتنفّذ (target_assert.sql) — الاتنين، مش واحد.
#
# الحالات وأكوادها:
#   مفيش NAZRA_EXPECTED_TARGET · صيغة مش ref · ref غلط · قاعدة مش مسجّلة  -> 4
#   الاستعلام التعريفي فشل · شكله مش متوقع · مش قادر أتحقق من الهوية        -> 6
# «مش مسجّلة» حالة معروفة (4)؛ «مش قادر أتحقق» حالة تانية (6) — ومفيش واحدة منهم
# بتكمل.

TARGET_GUARD_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TARGET_GUARD_PROBE="$TARGET_GUARD_DIR/target_identity.sql"

TG_EXPECTED=""
TG_REF=""
TG_ENV=""
TG_HOST_MARKER=""
TG_ADDR=""
TG_PORT=""
TG_DB=""

target_guard_refuse() {
  echo "REFUSED (target): $*" >&2
  exit 4
}

target_guard_unverifiable() {
  echo "REFUSED (identity unverifiable): $*" >&2
  exit 6
}

# التوقّع لازم يكون مستقل عن إعداد الاتصال: ملف `expected_target` جانب البوابة
# (بيتحفظ مع الكود) هو المصدر الأول. متغيّر البيئة مقبول بس لو الملف فاضي، ولو
# الاتنين موجودين لازم يتفقوا. `conn.sh` ممنوع يحتوي على NAZRA_EXPECTED_TARGET
# (الرانر بيرفض قبل ما يقرا البوابة) — عشان الغلطة اللي بتحرّك العنوان ماتحرّكش
# التوقّع معاه.
target_guard_expected() {
  local e="" fval="" f="$TARGET_GUARD_DIR/expected_target"
  if [ -f "$f" ]; then
    fval=$(grep -E '^ref:[a-z0-9]{20}$' "$f" | head -1)
    # سطر غير تعليق ومش ref صالح = إعداد غلط، ومش بيتجاهل بصمت.
    if [ -z "$fval" ] && grep -qvE '^[[:space:]]*(#|$)' "$f"; then
      target_guard_refuse "scripts/deploy/expected_target فيه سطر مش ref صالح — إعداد غلط، ومفيش تنفيذ."
    fi
  fi
  if [ -n "$fval" ]; then
    if [ -n "${NAZRA_EXPECTED_TARGET:-}" ] && [ "$NAZRA_EXPECTED_TARGET" != "$fval" ]; then
      target_guard_refuse "الملف expected_target بيقول '$fval' والبيئة بتقول '$NAZRA_EXPECTED_TARGET' — تعارض، ومفيش تنفيذ."
    fi
    e="$fval"
  else
    e="${NAZRA_EXPECTED_TARGET:-}"
  fi
  if [ -z "$e" ]; then
    target_guard_refuse "مفيش توقّع معلن (لا scripts/deploy/expected_target ولا NAZRA_EXPECTED_TARGET) — مفيش تنفيذ على وجهة مش معلنة.
  الاعتماد المقبول: ref:<project_ref>
  (host:<host>:<port> مش اعتماد — سجّل الهوية بـregister_target.sh واستخدم الـref.)"
  fi
  case "$e" in
    ref:*)
      # شكل ثابت: ref:<20 [a-z0-9]>. القيمة دي بتوصل لاستعلام جوه المعاملة،
      # فالشكل بيتحقق هنا قبل أي اتصال.
      case "${e#ref:}" in
        *[!a-z0-9]*) target_guard_refuse "ref فيه حروف مش مسموحة: '${e#ref:}' — المسموح [a-z0-9]{20}." ;;
      esac
      if [ "${#e}" -ne 24 ]; then
        target_guard_refuse "ref لازم ٢٠ حرف بالظبط (المدخل ${#e} مع البادئة) — الصيغة ref:<20 [a-z0-9]>."
      fi
      ;;
    host:*) target_guard_refuse "host مش اعتماد: '$e'. المضيف والمنفذ مش بيميّزوا قاعدة عن قاعدة. استخدم ref:<project_ref>." ;;
    *) target_guard_refuse "NAZRA_EXPECTED_TARGET بصيغة مش معروفة: '$e' (المقبول: ref:<project_ref>)" ;;
  esac
  printf '%s' "$e"
}

target_guard_assert() {
  local expected out nfields
  expected=$(target_guard_expected) || exit 4
  TG_EXPECTED="$expected"

  [ -f "$TARGET_GUARD_PROBE" ] || target_guard_unverifiable "target_identity.sql مش موجود جانب target_guard.sh."

  out=$(PGOPTIONS='-c default_transaction_read_only=on' "$PSQL" -X -At -q -f "$TARGET_GUARD_PROBE" 2>&1) || {
    echo "$out" >&2
    target_guard_unverifiable "استعلام تعريف الوجهة فشل — مش قادر أتحقق من الهوية، ومفيش تنفيذ."
  }

  # شكل صارم: سطر واحد، ستة حقول، ولا حقل فاضي. أي حاجة تانية = رفض (6).
  if [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" != "1" ]; then
    echo "$out" >&2
    target_guard_unverifiable "مخرج الاستعلام مش سطر واحد — الشكل مش متوقع."
  fi
  nfields=$(printf '%s' "$out" | awk -F'|' '{print NF}')
  if [ "$nfields" != "6" ]; then
    echo "$out" >&2
    target_guard_unverifiable "مخرج الاستعلام فيه $nfields حقل بدل 6 — الشكل مش متوقع."
  fi
  TG_REF=$(printf '%s' "$out" | cut -d'|' -f1)
  TG_ENV=$(printf '%s' "$out" | cut -d'|' -f2)
  TG_HOST_MARKER=$(printf '%s' "$out" | cut -d'|' -f3)
  TG_ADDR=$(printf '%s' "$out" | cut -d'|' -f4)
  TG_PORT=$(printf '%s' "$out" | cut -d'|' -f5)
  TG_DB=$(printf '%s' "$out" | cut -d'|' -f6)
  case "$TG_REF" in
    '') target_guard_unverifiable "ref فاضي في مخرج الاستعلام." ;;
  esac

  local want_ref
  want_ref=${expected#ref:}
  if [ "$TG_REF" = "NO_IDENTITY_TABLE" ]; then
    target_guard_unverifiable "مفيش جدول deployment_identity — الهوية مش قابلة للتحقق (مش نفس «مش مسجّلة»). طبّق الترحيل 20261231123000 الأول."
  fi
  if [ "$TG_REF" = "UNREADABLE" ]; then
    target_guard_unverifiable "فيه صف هوية بس مش مقروء (RLS أو project_ref فاضي) — الهوية مش قابلة للتحقق، مش «مش مسجّلة»."
  fi
  if [ "$TG_REF" = "UNREGISTERED" ]; then
    target_guard_refuse "القاعدة ($TG_ADDR:$TG_PORT/$TG_DB) مش مسجّلة بهوية، والمقصود ref:$want_ref.
  سجّل الهوية الأول: scripts/deploy/register_target.sh"
  fi
  if [ "$TG_REF" != "$want_ref" ]; then
    target_guard_refuse "الوجهة غلط — مش هننفذ.
  المقصود : ref:$want_ref
  اللي متصل بيه فعلاً: ref:$TG_REF · environment:$TG_ENV · $TG_ADDR:$TG_PORT/$TG_DB"
  fi
}
