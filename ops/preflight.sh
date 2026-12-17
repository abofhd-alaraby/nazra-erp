#!/usr/bin/env bash
# ops/preflight.sh — تحقق وإرسال في خطوة واحدة.
#
# نفس الملف المحلي بيتقرا لنسخة مؤقتة، بيتحسب عليها، بيتقارن، وبيتبعت لـpsql
# في نفس الاستدعاء. مفيش فاصل بين التحقق والإرسال.
#
# ON_ERROR_STOP مفروض هنا، مش متروك للمستدعي: أي خطأ SQL بيوقف psql وبيرجع
# كود غير صفر، والتنظيف بيحصل بعد psql (مفيش exec).
#
# الاستخدام:
#   DB_URL='postgresql://…' ./ops/preflight.sh <file> <approved_sha256> [psql args…]
set -uo pipefail

file="${1:?usage: preflight.sh <file> <approved_sha256> [psql args...]}"
approved="${2:?usage: preflight.sh <file> <approved_sha256> [psql args...]}"
shift 2

[ -f "$file" ] || { echo "PREFLIGHT_FILE_MISSING: $file" >&2; exit 2; }
if [ -z "${DB_URL:-}" ]; then echo "PREFLIGHT_DB_URL_MISSING" >&2; exit 2; fi

work="$(mktemp)"
trap 'rm -f "$work"' EXIT INT TERM

cp -- "$file" "$work"
actual="$(sha256sum "$work" | cut -d' ' -f1)"

if [ "$actual" != "$approved" ]; then
  echo "PREFLIGHT_SHA_MISMATCH" >&2
  echo "  file     : $file" >&2
  echo "  actual   : $actual" >&2
  echo "  approved : $approved" >&2
  exit 3
fi

echo "PREFLIGHT_OK $file $actual"

psql "$DB_URL" -v ON_ERROR_STOP=1 "$@" \
  -c "SET nazra.pkg_sha256='${actual}';" \
  -f "$work"
rc=$?

rm -f "$work"
trap - EXIT INT TERM
exit $rc
