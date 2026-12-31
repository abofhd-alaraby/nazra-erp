#!/usr/bin/env bash
# target_guard.sh — بوابة الوجهة. تُقرأ (source) من run_package.sh، مش سكربت بيتشغل لوحده.
#
# ليه موجودة: البوابة القديمة كانت بتسأل «فيه PGHOST؟» — وده مش سؤال. أي PGHOST غير
# فاضي كان بيعدّي، فالسكربت كان بيثبت إنه شايف عنوان، مش إنه على القاعدة اللي قاصدها.
# حادثة 2026-12-30 00:07Z: حزمتين اتنزلوا على المنشورة والاوپراتور فاكر إنه على حاجة تانية.
#
# السؤال اللي بتسأله البوابة: «القاعدة اللي أنا متصل بيها بتقول إنها مين، وهو ده اللي أنا قاصده؟»
# والإجابة بتيجي من السيرفر (inet_server_addr/inet_server_port) ومن صف الهوية اللي جوه القاعدة،
# مش من متغيرات الاتصال اللي المتصل كتبها بنفسه.
#
# القواعد:
#   1. NAZRA_EXPECTED_TARGET إجباري. مفيش قيمة افتراضية: الافتراضي تخمين عن قاعدة هتتغير.
#      الصيغ: ref:<project_ref>   أو   host:<host>:<port>
#   2. استعلام التعريف بيتشغل على اتصال للقراءة فقط (default_transaction_read_only=on).
#   3. قاعدة مسجّلة بهوية: لازم تتكلم معاها بالـref. صيغة host مرفوضة — عشان مايبقاش فيه
#      طريق تعلن بيه وجهة من غير ما تسأل القاعدة هي مين.
#   4. قاعدة ليها هوية environment='published' مستحيل تتكلم معاها غير بـref مطابق.
#   5. الرفض بيحصل قبل أي جملة ممكن تكتب: البوابة دي أول حاجة بعد قراءة conn.sh،
#      وقبل بوابة النسخة الاحتياطية وقبل تنفيذ الحزمة.
#   6. الرفض = exit 4 (نفس كود الرفض اللي باقي البوابات بتستخدمه).

TARGET_GUARD_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TARGET_GUARD_PROBE="$TARGET_GUARD_DIR/target_identity.sql"

TG_EXPECTED=""
TG_REF=""
TG_ENV=""
TG_HOST_MARKER=""
TG_ADDR=""
TG_PORT=""
TG_DB=""

# العنوان في القاعدة ممكن يرجع بقناع شبكة (127.0.0.1/32) لو حد استخدم ::text بدل
# host(). القناع مش جزء من هوية الوجهة، فبينشال من الطرفين قبل المقارنة.
tg_norm_host() { printf '%s' "${1%%/*}"; }

target_guard_refuse() {
  echo "REFUSED (target): $*" >&2
  exit 4
}

# NAZRA_EXPECTED_TARGET is required and has no default.
target_guard_expected() {
  local e="${NAZRA_EXPECTED_TARGET:-}"
  if [ -z "$e" ]; then
    target_guard_refuse "NAZRA_EXPECTED_TARGET مش متحدد — مفيش تنفيذ على وجهة مش معلنة.
  الصيغ: ref:<project_ref>  ·  host:<host>:<port>
  مثال محلي: export NAZRA_EXPECTED_TARGET=host:127.0.0.1:5434"
  fi
  case "$e" in
    ref:?*|host:?*) : ;;
    *) target_guard_refuse "NAZRA_EXPECTED_TARGET بصيغة مش معروفة: '$e' (المقبول: ref:<ref> أو host:<host>:<port>)" ;;
  esac
  printf '%s' "$e"
}

# target_guard_assert — بيقرا هوية القاعدة ويقارنها بالمقصود، أو يرفض.
target_guard_assert() {
  local expected out line
  expected=$(target_guard_expected) || exit 4
  TG_EXPECTED="$expected"

  [ -f "$TARGET_GUARD_PROBE" ] || target_guard_refuse "target_identity.sql مش موجود جانب target_guard.sh — مش هننفذ بلا استعلام تعريف."

  out=$(PGOPTIONS='-c default_transaction_read_only=on' "$PSQL" -X -At -q -f "$TARGET_GUARD_PROBE" 2>&1) || {
    echo "$out" >&2
    target_guard_refuse "استعلام تعريف الوجهة فشل. مش هننفذ على قاعدة مش قادر أقرأ هويتها."
  }
  line=$(printf '%s\n' "$out" | tail -1)
  TG_REF=$(printf '%s' "$line" | cut -d'|' -f1)
  TG_ENV=$(printf '%s' "$line" | cut -d'|' -f2)
  TG_HOST_MARKER=$(printf '%s' "$line" | cut -d'|' -f3)
  TG_ADDR=$(printf '%s' "$line" | cut -d'|' -f4)
  TG_PORT=$(printf '%s' "$line" | cut -d'|' -f5)
  TG_DB=$(printf '%s' "$line" | cut -d'|' -f6)

  case "$TG_REF" in
    ''|*'|'*) target_guard_refuse "مخرج استعلام التعريف مش مفهوم: '$line'" ;;
  esac

  local want_kind want_value want_host want_port
  want_kind=${expected%%:*}
  want_value=${expected#*:}

  case "$want_kind" in
    ref)
      if [ "$TG_REF" = "UNREGISTERED" ]; then
        target_guard_refuse "القاعدة ($TG_ADDR:$TG_PORT/$TG_DB) مش مسجّلة بهوية، والمقصود ref:$want_value.
  سجّل الهوية الأول: scripts/deploy/register_target.sh"
      fi
      if [ "$TG_REF" != "$want_value" ]; then
        target_guard_refuse "الوجهة غلط — مش هننفذ.
  المقصود : ref:$want_value
  اللي متصل بيه فعلاً: ref:$TG_REF · environment:$TG_ENV · $TG_ADDR:$TG_PORT/$TG_DB"
      fi
      ;;
    host)
      want_host=${want_value%:*}
      want_port=${want_value##*:}
      if [ "$TG_REF" != "UNREGISTERED" ]; then
        target_guard_refuse "القاعدة ($TG_ADDR:$TG_PORT/$TG_DB) مسجّلة بهوية ref:$TG_REF، وصيغة host مرفوضة مع قاعدة مسجّلة.
  استخدم: NAZRA_EXPECTED_TARGET=ref:$TG_REF"
      fi
      if [ "$TG_ENV" = "published" ]; then
        target_guard_refuse "قاعدة بتعلن environment=published مش بتتنفذ عليها بصيغة host."
      fi
      if [ "$(tg_norm_host "$TG_ADDR")" != "$(tg_norm_host "$want_host")" ] || [ "$TG_PORT" != "$want_port" ]; then
        target_guard_refuse "الوجهة غلط — مش هننفذ.
  المقصود : host:$want_host:$want_port
  اللي متصل بيه فعلاً: $TG_ADDR:$TG_PORT/$TG_DB (ref:$TG_REF)"
      fi
      ;;
  esac
}
