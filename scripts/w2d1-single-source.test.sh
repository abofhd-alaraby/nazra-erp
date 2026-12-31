#!/usr/bin/env bash
# اختبار حارس المصدر الواحد (scripts/w2d1-single-source.mjs).
# بيحاكي ترحيل لاحق بيعيد تعريف جسم اللوحة — زي مولّد #99 — وبيتأكد إن الحارس
# بيرفض الجسم القديم وبيقبل الجسم اللي شايل علامات D1.
# كل ملفات المحاكاة بتتشال في trap، والشجرة بتفضل نضيفة بعد التشغيل.
set -uo pipefail
DIR=supabase/migrations
SIM="$DIR/20261231130000_simulated_99.sql"
SIM2="$DIR/20261231130001_simulated_99b.sql"
fail=0
cleanup() { rm -f "$SIM" "$SIM2"; }
trap cleanup EXIT

run() { node scripts/w2d1-single-source.mjs >/tmp/w2d1-ss.out 2>&1; echo $?; }

cleanup
rc=$(run); [ "$rc" = "0" ] && echo "PASS  شجرة بلا تعريف لاحق ⇒ rc=0" || { echo "FAIL  شجرة بلا تعريف لاحق ⇒ rc=$rc"; fail=1; }

printf 'create or replace function public._money_impl_get_dashboard_overview() returns jsonb language plpgsql as $$ begin return %s; end $$;\n' "'{}'::jsonb" > "$SIM"
rc=$(run); [ "$rc" = "1" ] && echo "PASS  تعريف لاحق بلا علامات D1 ⇒ rc=1" || { echo "FAIL  تعريف لاحق بلا علامات D1 ⇒ rc=$rc"; fail=1; }
grep -q '20261231130000_simulated_99.sql' /tmp/w2d1-ss.out && echo "PASS  الرسالة بتسمّي الملف" || { echo "FAIL  الرسالة مش بتسمّي الملف"; fail=1; }

printf 'create or replace function public._money_impl_get_dashboard_overview() returns jsonb language plpgsql as $$ begin\n  -- ii.tenant_id = v_tenant\n  return jsonb_build_object(%s, %s::jsonb);\nend $$;\n' "'integrity'" "'{}'" > "$SIM"
rc=$(run); [ "$rc" = "0" ] && echo "PASS  تعريف لاحق شايل العلامات ⇒ rc=0" || { echo "FAIL  تعريف لاحق شايل العلامات ⇒ rc=$rc"; fail=1; }

# ملفين لاحقين بيعرّفوا نفس الهدف = ترتيب غامض، حتى لو الاتنين شايلين العلامات.
cp "$SIM" "$SIM2"
rc=$(run); [ "$rc" = "1" ] && echo "PASS  تعريفان لاحقان لنفس الهدف ⇒ rc=1" || { echo "FAIL  تعريفان لاحقان ⇒ rc=$rc"; fail=1; }

cleanup
echo "== حارس المصدر الواحد: $([ "$fail" = "0" ] && echo نجح || echo فشل) =="
[ "$fail" = "0" ]
