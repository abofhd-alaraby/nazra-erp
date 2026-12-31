#!/usr/bin/env bash
# غلاف. **مفيش اسم افتراضي:** لازم هدف صريح مطابق لـ t_chain_<معرّف تشغيل>.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
[ $# -ge 1 ] && [ -n "${1:-}" ] || { echo "مطلوب اسم قاعدة اختبار صريح (t_chain_<معرّف>)"; exit 2; }
exec python3 supabase/verification/10-documents/rollback_chain.py "$1"
