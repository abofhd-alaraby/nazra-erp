#!/usr/bin/env bash
# ops/preflight.sh — تحقق وإرسال في خطوة واحدة.
#
# نفس الملف المحلي بيتقرا لنسخة مؤقتة، بيتحسب عليها، بيتقارن، وبيتبعت لـpsql
# في نفس الاستدعاء. مفيش فاصل بين التحقق والإرسال.
#
# ============ التغييرات في v2 (على v1) ============
#  ١) **مفيش أي وسيط إضافي.** v1 كان بيمرّر "$@" **بعد** -v ON_ERROR_STOP=1، فأي
#     مستدعي يقدر يمرّر -v ON_ERROR_STOP=0 فياخد مكانه، أو -f/-c بملف أو أمر تاني
#     يتنفّذ قبل الملف المتحقق منه. v2 بيرفض أي وسيط إضافي قبل أي اتصال
#     (PREFLIGHT_ARG_REJECTED · exit 2) — مفيش قائمة بيضا، مفيش وسيط.
#  ٢) **ON_ERROR_STOP آخر حاجة قبل -c/-f** ومفيش حاجة بعده تقدر تلغيه، و-X
#     بيمنع قراءة .psqlrc (اللي كان يقدر يغيّر الإعداد أو ينفّذ أوامر).
#  ٣) **set -euo pipefail** + فحص صريح لـmktemp وcp وsha256sum: فشل أي خطوة تحضير
#     بيرجع exit غير صفر برسالة واضحة، مش انهيار صامت.
#  ٤) **trap واحد على EXIT** بينضّف الملف المؤقت في كل المسارات (نجاح · فشل ·
#     خروج مبكر · مقاطعة)، ومش بيتشال قبل الخروج.
#  ٥) فحص صيغة البصمة المعتمدة (٦٤ خانة hex) قبل أي اتصال، ومقارنة بحروف صغيرة.
#
# الاستخدام:
#   DB_URL='postgresql://…' ./ops/preflight.sh <file> <approved_sha256>
#
# أكواد الخروج:
#   2 = استخدام/شرط مسبق (وسيط مرفوض · ملف ناقص · DB_URL ناقص · بصمة بصيغة غلط)
#   3 = البصمة مش مطابقة للمعتمدة
#   غير كده = كود psql نفسه (مع ON_ERROR_STOP=1 خطأ SQL بيرجع 3 من psql)
set -euo pipefail
umask 077

usage() { echo "usage: DB_URL='postgresql://…' preflight.sh <file> <approved_sha256>" >&2; }

file="${1:-}"
approved="${2:-}"
if [ -z "$file" ] || [ -z "$approved" ]; then
  echo "PREFLIGHT_USAGE" >&2
  usage
  exit 2
fi
shift 2

# (١) مفيش وسائط إضافية. الفحص قبل أي اتصال وقبل أي قراءة ملف.
if [ "$#" -gt 0 ]; then
  echo "PREFLIGHT_ARG_REJECTED: السكربت مش بيقبل أي وسيط إضافي — أول وسيط مرفوض: $1" >&2
  echo "  الممنوع بالاسم: -v --set -c --command -f --file -d --dbname -o -L --log-file -a --echo-all" >&2
  echo "  لو محتاج إعداد إضافي، حطّه في الملف نفسه أو في DB_URL." >&2
  exit 2
fi

[ -f "$file" ] || { echo "PREFLIGHT_FILE_MISSING: $file" >&2; exit 2; }
command -v psql >/dev/null 2>&1 || { echo "PREFLIGHT_PSQL_MISSING" >&2; exit 2; }
[ -n "${DB_URL:-}" ] || { echo "PREFLIGHT_DB_URL_MISSING" >&2; exit 2; }

approved="${approved,,}"
case "$approved" in
  *[!0-9a-f]*) echo "PREFLIGHT_SHA_INVALID: البصمة المعتمدة مش hex" >&2; exit 2 ;;
esac
[ "${#approved}" -eq 64 ] || { echo "PREFLIGHT_SHA_INVALID: البصمة المعتمدة مش ٦٤ خانة (${#approved})" >&2; exit 2; }

# (٤) trap واحد على EXIT — بينضّف في كل المسارات ومش بيتشال قبل الخروج.
work="$(mktemp)" || { echo "PREFLIGHT_MKTEMP_FAILED" >&2; exit 2; }
trap 'rm -f "$work"' EXIT

cp -- "$file" "$work" || { echo "PREFLIGHT_COPY_FAILED: $file" >&2; exit 2; }
sum_out="$(sha256sum -- "$work")" || { echo "PREFLIGHT_SHA_TOOL_FAILED" >&2; exit 2; }
actual="${sum_out%% *}"

if [ "$actual" != "$approved" ]; then
  echo "PREFLIGHT_SHA_MISMATCH" >&2
  echo "  file     : $file" >&2
  echo "  actual   : $actual" >&2
  echo "  approved : $approved" >&2
  exit 3
fi

echo "PREFLIGHT_OK $file $actual"

# (٢) -X (مفيش psqlrc) · ON_ERROR_STOP آخر متغيّر قبل -c/-f · مفيش "$@" بعده.
rc=0
psql -X "$DB_URL" -v ON_ERROR_STOP=1 \
  -c "SET nazra.pkg_sha256='${actual}';" \
  -f "$work" || rc=$?

echo "PREFLIGHT_EXIT rc=$rc"
exit "$rc"
