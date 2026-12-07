#!/usr/bin/env bash
# guard-project-ref.sh — يمنع أي أمر Supabase CLI من التوجّه لمشروع غير المنشور.
# الاستخدام: bash scripts/guard-project-ref.sh   (يرجع 0 = سليم، 1 = موقوف)
set -euo pipefail
EXPECTED_REF="duturldzxmligtqhnzwx"
fail=0

cfg="supabase/config.toml"
if [ -f "$cfg" ]; then
  got="$(grep -E '^project_id[[:space:]]*=' "$cfg" | head -1 | sed -E 's/.*"([^"]+)".*/\1/')"
  if [ "$got" != "$EXPECTED_REF" ]; then
    echo "BLOCKED: supabase/config.toml project_id=$got (expected $EXPECTED_REF)" >&2
    fail=1
  fi
fi

tracked="$(git ls-files 'supabase/.temp/*' 2>/dev/null || true)"
if [ -n "$tracked" ]; then
  echo "BLOCKED: supabase/.temp/ متتبَّع في git: $tracked" >&2
  fail=1
fi

if [ -n "${SUPABASE_PROJECT_ID:-}" ] && [ "${SUPABASE_PROJECT_ID}" != "$EXPECTED_REF" ]; then
  echo "BLOCKED: SUPABASE_PROJECT_ID في البيئة بيشاور على $SUPABASE_PROJECT_ID (expected $EXPECTED_REF)" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  echo "الريبو ده مش بيستهدف المشروع القديم. الـmigrations بتمشي بـ supabase/runner/ + psql، مش 'supabase db push'." >&2
  exit 1
fi
echo "OK: project ref مثبَّت على $EXPECTED_REF · supabase/.temp غير متتبَّع"
