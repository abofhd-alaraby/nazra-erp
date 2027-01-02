#!/usr/bin/env bash
# اختبار حارس المصدر الواحد (scripts/w2d1-single-source.mjs).
# بيشتغل على **مجلد مؤقت** (`--dir`)، مش على supabase/migrations الحقيقي:
# الاختبار القديم كان بيحط ملفات محاكاة جوه الشجرة، واتعارض مع
# 20261231130000_money_impl_from_latest.sql الحقيقي في الفرع المجمّع.
set -uo pipefail
ANCHOR=supabase/migrations/$(ls supabase/migrations | grep '_w2_d1_dashboard_tenant_scope.sql$' | head -1)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail=0
run() { node scripts/w2d1-single-source.mjs --dir "$TMP" >/tmp/w2d1-ss.out 2>&1; echo $?; }
reset() { rm -rf "$TMP"; mkdir -p "$TMP"; cp "$ANCHOR" "$TMP/"; }

reset
rc=$(run); [ "$rc" = "0" ] && echo "PASS  شجرة بلا تعريف لاحق ⇒ rc=0" || { echo "FAIL  شجرة بلا تعريف لاحق ⇒ rc=$rc"; fail=1; }

printf 'create or replace function public._money_impl_get_dashboard_overview() returns jsonb language plpgsql as $$ begin return %s; end $$;\n' "'{}'::jsonb" > "$TMP/20261231130000_simulated_99.sql"
rc=$(run); [ "$rc" = "1" ] && echo "PASS  تعريف لاحق بلا علامات D1 ⇒ rc=1" || { echo "FAIL  تعريف لاحق بلا علامات D1 ⇒ rc=$rc"; fail=1; }
grep -q 'simulated_99.sql' /tmp/w2d1-ss.out && echo "PASS  الرسالة بتسمّي الملف" || { echo "FAIL  الرسالة مش بتسمّي الملف"; fail=1; }

printf 'create or replace function public._money_impl_get_dashboard_overview() returns jsonb language plpgsql as $$ begin\n  -- ii.tenant_id = v_tenant\n  return jsonb_build_object(%s, %s::jsonb);\nend $$;\n' "'integrity'" "'{}'" > "$TMP/20261231130000_simulated_99.sql"
rc=$(run); [ "$rc" = "0" ] && echo "PASS  تعريف لاحق شايل العلامات ⇒ rc=0" || { echo "FAIL  تعريف لاحق شايل العلامات ⇒ rc=$rc"; fail=1; }

cp "$TMP/20261231130000_simulated_99.sql" "$TMP/20261231130001_simulated_99b.sql"
rc=$(run); [ "$rc" = "1" ] && echo "PASS  تعريفان لاحقان لنفس الهدف ⇒ rc=1" || { echo "FAIL  تعريفان لاحقان ⇒ rc=$rc"; fail=1; }

echo "== حارس المصدر الواحد: $([ "$fail" = "0" ] && echo نجح || echo فشل) =="
[ "$fail" = "0" ]
