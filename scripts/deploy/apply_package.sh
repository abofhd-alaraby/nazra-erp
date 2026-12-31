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
FILE="${1:?usage: apply_package.sh <file.sql> <expected_sha256> [fn_regex] — التنفيذ بقى من run_package.sh، والهاش إجباري}"
EXPECT="${2:?expected sha256 is required - no hash, no execution}"
HERE=$(cd "$(dirname "$0")" && pwd)
echo "apply_package.sh: بيحوّل لـrun_package.sh — البوابات والسجل من مكان واحد."
exec "$HERE/run_package.sh" "$@"
