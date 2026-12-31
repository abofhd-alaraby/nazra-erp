#!/usr/bin/env bash
# غلاف: المنطق في rollback_chain.py — قياس بعد كل خطوة، بلا اقتطاع، وبنسبة الملف المسؤول.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
exec python3 supabase/verification/10-documents/rollback_chain.py "${1:-t_chain}"
