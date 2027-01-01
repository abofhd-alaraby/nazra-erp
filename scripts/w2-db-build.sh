#!/usr/bin/env bash
# ============================================================================
# بناء قاعدة الاختبار من ترحيلات الكوميت — بمخرج يشرح نفسه.
# الاستخدام: scripts/w2-db-build.sh [start|reset|start+reset]   (الافتراضي start+reset)
#
# ليه السكربت ده موجود: خطوة البناء في CI سقطت عشوائيًا (نفس الكوميت نجح مرة
# وفشل مرة) والجوب بيموت قبل خطوة الفحص، واللوجات مش مقروءة من غير توكن.
# فالمخرج كله بيتسجل، والفشل بيطلع `::error` مصنَّف (rate limit / بورت / سحب
# صورة / ترحيل) + آخر سطور الخطأ، وإعادة المحاولة **مكتوبة** (مفيش إعادة صامتة).
# ============================================================================
set -uo pipefail
mode="${1:-start+reset}"
log="${DB_BUILD_LOG:-/tmp/db-build.log}"
: > "$log"

classify() {
  if grep -qiE 'toomanyrequests|pull rate limit|rate limit' "$log"; then echo "سحب صور Docker اتحدّد (rate limit)"; return; fi
  if grep -qiE 'port is already allocated|address already in use' "$log"; then echo "بورت مشغول على الـrunner"; return; fi
  if grep -qiE 'failed to pull|error pulling image|manifest unknown|TLS handshake timeout|i/o timeout|connection reset|503|502' "$log"; then echo "فشل سحب صورة من الـregistry"; return; fi
  if grep -qiE 'failed to apply migration|migration .* failed' "$log"; then echo "ترحيل فشل"; return; fi
  echo "السبب مش معروف من المخرج"
}

annotate() {
  local why="$1" detail
  detail=$(grep -iE 'error|fatal|failed|toomanyrequests' "$log" | tail -n 3 | tr '\n' ' ' | tr -s ' ' || true)
  if [ -z "${detail// /}" ]; then
    detail=$(tail -n 3 "$log" | tr '\n' ' ' | tr -s ' ' || true)
  fi
  detail=${detail//'%'/'%25'}
  detail=$(printf '%s' "$detail" | cut -c1-800)
  echo "::error title=db build::$why — $detail"
}

if [ "$mode" = "start" ] || [ "$mode" = "start+reset" ]; then
  attempt=1
  while : ; do
    if npx --yes supabase@2 start >>"$log" 2>&1; then
      echo "supabase start: تمام (محاولة $attempt)"
      break
    fi
    why=$(classify)
    echo "محاولة $attempt من 2 لـsupabase start فشلت: $why"
    if [ "$attempt" -ge 2 ]; then annotate "$why (supabase start)"; exit 1; fi
    attempt=$((attempt+1))
    echo "إعادة محاولة واحدة بعد تنظيف الحاويات (20 ثانية)"
    npx --yes supabase@2 stop --no-backup >>"$log" 2>&1 || true
    sleep 20
  done
fi

if [ "$mode" = "reset" ] || [ "$mode" = "start+reset" ]; then
  if ! npx --yes supabase@2 db reset --yes >>"$log" 2>&1; then
    annotate "$(classify) — في db reset"
    exit 1
  fi
  echo "db reset: تمام"
fi
