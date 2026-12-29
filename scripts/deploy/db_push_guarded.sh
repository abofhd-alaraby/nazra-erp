#!/usr/bin/env bash
# db_push_guarded.sh — الغلاف الوحيد المسموح لـ`supabase db push`.
#
# المشكلة المقاسة (CLI 3.8.0، 29 ديسمبر): `supabase db push` عريان **بيشتغل على
# الستاك المحلي** (127.0.0.1:54322) مش على المشروع المستضاف — مساعدة الـCLI
# نفسها بتقول: "Local by default. Pass --remote for the linked project".
# يعني على جهاز فيه Docker شغال، الدفع العريان بينجح أخضر والقاعدة المنشورة
# مالمساهاش. نجاح مش هو النتيجة.
#
# الغلاف بيمنع ده من تلات حتت:
#   ١) مفيش ref => مفيش تنفيذ. الـref من supabase/config.toml (project_id) أو من
#      SUPABASE_PROJECT_REF، وبيتطابقوا لو الاتنين موجودين.
#   ٢) الأمر بيتبني بـ--remote=<ref> صريح دايمًا. مفيش تمرير لـ--remote عريان
#      (اللي معناه "المشروع المربوط" وبيسيب supabase/.temp يحكم).
#   ٣) إصدار الـCLI بيتقاس ويُطبع، ومرفوض لو أقل من 3 — معنى الهدف اتغيّر بالإصدار.
#
#   ./scripts/deploy/db_push_guarded.sh              # dry run
#   APPLY=1 ./scripts/deploy/db_push_guarded.sh      # دفع فعلي
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
CFG=$ROOT/supabase/config.toml

[ -f "$CFG" ] || { echo "REFUSED: مفيش $CFG"; exit 2; }
CFG_REF=$(grep -E '^[[:space:]]*project_id[[:space:]]*=' "$CFG" | head -1 | sed -E 's/.*=[[:space:]]*"([^"]+)".*/\1/')
ENV_REF=${SUPABASE_PROJECT_REF:-}
REF=${ENV_REF:-$CFG_REF}

if [ -z "$REF" ]; then
  echo "REFUSED: مفيش project ref — config.toml مفيهوش project_id ومفيش SUPABASE_PROJECT_REF."
  exit 4
fi
if [ -n "$ENV_REF" ] && [ -n "$CFG_REF" ] && [ "$ENV_REF" != "$CFG_REF" ]; then
  echo "REFUSED: SUPABASE_PROJECT_REF=$ENV_REF مش مطابق لـconfig.toml project_id=$CFG_REF."
  echo "  واحد منهم غلط. صحّحه بدل ما الدفع يروح مشروع تاني."
  exit 4
fi

CLI_VER=$(npx --yes supabase@latest --version 2>/dev/null | grep -v 'npm notice' | tail -1)
MAJOR=${CLI_VER%%.*}
case "$MAJOR" in ''|*[!0-9]*) echo "REFUSED: مقدرتش أقرا إصدار الـCLI ($CLI_VER)"; exit 4;; esac
if [ "$MAJOR" -lt 3 ]; then
  echo "REFUSED: CLI $CLI_VER — قبل v3 معنى الهدف كان مختلف. ثبّت v3+."
  exit 4
fi

echo "CLI: $CLI_VER"
echo "TARGET: $REF   (من $([ -n "$ENV_REF" ] && echo SUPABASE_PROJECT_REF || echo config.toml))"
echo "MODE: $([ "${APPLY:-0}" = "1" ] && echo 'APPLY — دفع فعلي' || echo 'DRY RUN — مفيش كتابة')"

if [ "${APPLY:-0}" = "1" ]; then
  cd "$ROOT" && exec npx --yes supabase@latest db push --remote="$REF" --include-all --yes "$@"
else
  cd "$ROOT" && exec npx --yes supabase@latest db push --remote="$REF" --include-all --dry-run "$@"
fi
