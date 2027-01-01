#!/usr/bin/env bash
# apply_package.sh — يافطة على الباب الوحيد، مش باب تاني.
#
#   ./apply_package.sh <file.sql> <expected_sha256> [<function_regex>]
#
# كان إيه: سكربت مستقل بوابته الوحيدة هي النسخة الاحتياطية، وPGHOST افتراضي
# 127.0.0.1 وPGPORT افتراضي 5434 — يعني باب خلفي بلا هوية وبلا سجل: أي حزمة
# تعدي من غير ما حد يسأل «القاعدة دي مين»، ومن غير صف في migration_log.
#
# بقى إيه: exec على run_package.sh بنفس الوسائط. مفيش منطق مكرر، ومفيش بوابة
# بتتشبه ببوابة: نفس الملف، نفس البوابات (الهاش · SQL بلا تحكم معاملة · هوية
# الوجهة · النسخة الاحتياطية · البصمة)، ونفس صف السجل.
#
# الهاش إجباري هنا كمان: «الحزمة دي بالظبط» جزء من البوابة، مش رفاهية.
set -uo pipefail
# ٢ مش ١: «مش قادر يشتغل» في عيلة البوابات دي ليها رقمها (٢)، و«١» مش بيطلع من هنا
# خالص — عشان مايتلخبطش مع اصطلاح ١=مخالفة في بوابات تانية في الريبو.
if [ -z "${1:-}" ]; then
  echo "usage: apply_package.sh <file.sql> <expected_sha256> [fn_regex] — التنفيذ من run_package.sh، والهاش إجباري"
  exit 2
fi
if [ -z "${2:-}" ]; then
  echo "expected sha256 is required - no hash, no execution"
  exit 2
fi
FILE="$1"
EXPECT="$2"
HERE=$(cd "$(dirname "$0")" && pwd)
echo "apply_package.sh: بيحوّل لـrun_package.sh — البوابات والسجل من مكان واحد."
exec "$HERE/run_package.sh" "$@"
