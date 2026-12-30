#!/usr/bin/env bash
# =====================================================================
# H02 — اختبار التزامن: تجهيزان بنفس السلَج في نفس اللحظة
#
# بيتشغّل مرتين psql متوازيين على نفس القاعدة. المتوقع: واحد بس ينجح،
# والتاني يرفض SLUG_TAKEN. لو الاتنين نجحوا يبقى القفل مش شغّال (النواة
# بتولّد سلَجًا بديل -xxxx وده اللي القفل بيمنعه).
#
# التشغيل:  DATABASE_URL=postgres://... bash supabase/tests/h02_provision_concurrency.sh
# المخرجات: جدول نتيجة + كود خروج 0 لو النتيجة صح، 1 لو غلط.
# =====================================================================
set -u

: "${DATABASE_URL:?DATABASE_URL مطلوب}"
PSQL=(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -At)

slug="conc-$(date +%s)-$$"
out1=$(mktemp); out2=$(mktemp); err1=$(mktemp); err2=$(mktemp)

# مالك منصة (super_admin) + مرشّح مالك متاح
read -r admin owner <<<"$("${PSQL[@]}" -c "
  select pa.user_id, c.id
    from public.platform_admins pa
    cross join lateral public.platform_owner_candidates(null, 1) c
   where pa.is_active and pa.role = 'super_admin'
   order by pa.created_at
   limit 1;")"

if [ -z "${admin:-}" ] || [ -z "${owner:-}" ]; then
  echo "تعذّر التجهيز: مفيش مالك منصة super_admin أو مفيش مرشّح مالك." >&2
  exit 1
fi

run_one() {
  local out=$1 err=$2
  "${PSQL[@]}" -c "
    select set_config('request.jwt.claims',
      json_build_object('sub', '$admin', 'role', 'authenticated')::text, false);
    select set_config('role', 'authenticated', false);
    begin;
    select public.platform_provision_tenant_for_owner(
      '$owner', 'شركة تزامن', 'مالك تزامن', '$slug', 14);
    commit;" >"$out" 2>"$err"
  echo $?
}

run_one "$out1" "$err1" >"$out1.code" &
p1=$!
run_one "$out2" "$err2" >"$out2.code" &
p2=$!
wait $p1 $p2
c1=$(cat "$out1.code"); c2=$(cat "$out2.code")

# التنظيف: الحذف الفعلي للشركة ممنوع (activity_logs append-only — ZA001)،
# فبنسجّل المعرّف بدل ما نفشل بصمت.
leftover=$("${PSQL[@]}" -c "select id from public.tenants where slug = '$slug';" 2>/dev/null | head -1)
"${PSQL[@]}" -c "delete from public.tenants where slug = '$slug';" >/dev/null 2>&1
leftover_after=$("${PSQL[@]}" -c "select id from public.tenants where slug = '$slug';" 2>/dev/null | head -1)

successes=0
[ "$c1" -eq 0 ] && successes=$((successes + 1))
[ "$c2" -eq 0 ] && successes=$((successes + 1))
taken=$(grep -l "SLUG_TAKEN" "$err1" "$err2" 2>/dev/null | wc -l | tr -d ' ')

printf '%-42s %s\n' "السلَج" "$slug"
printf '%-42s %s\n' "نداء 1 (كود الخروج)" "$c1"
printf '%-42s %s\n' "نداء 2 (كود الخروج)" "$c2"
printf '%-42s %s\n' "عدد النجاح" "$successes"
printf '%-42s %s\n' "عدد الرفض بـSLUG_TAKEN" "$taken"
if [ -n "$leftover_after" ]; then
  printf '%-42s %s\n' "تنظيف" "الشركة لسه موجودة ($leftover_after) — الحذف الفعلي ممنوع بـZA001"
fi

if [ "$successes" -eq 1 ] && [ "$taken" -eq 1 ]; then
  printf '%-42s %s\n' "النتيجة" "نجح — واحد بس اتقبل، والتاني اترفض SLUG_TAKEN"
  rm -f "$out1" "$out2" "$err1" "$err2" "$out1.code" "$out2.code"
  exit 0
fi

printf '%-42s %s\n' "النتيجة" "فشل — راجع stderr تحت"
echo '--- نداء 1:'; sed -n 1,6p "$err1"
echo '--- نداء 2:'; sed -n 1,6p "$err2"
exit 1
