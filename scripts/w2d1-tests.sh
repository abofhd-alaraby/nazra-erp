#!/usr/bin/env bash
# W2-D1 · اختبارات نطاق الشركة في get_dashboard_overview (بلا بوابة مال — مش نطاق الحزمة)
set -uo pipefail
DB="${DB:-postgres://postgres@/postgres?host=/tmp/pg/lab}"
PSQL=(psql "$DB" -X -q -tA -v ON_ERROR_STOP=1)
TA=11111111-1111-1111-1111-111111111111; TB=22222222-2222-2222-2222-222222222222
U_ADMIN=aaaaaaaa-0000-0000-0000-000000000001
# (مراجعة #96، البند ٤) هوية مستخدم المبيعات: كانت مستخدمة في T5 وغير معرّفة هنا،
# وset -u بيوقّف السكربت عليها **قبل** ما يوصل لاختبار التفويض — فالفشل بيبان
# كأنه فشل الاختبار. الهوية بتتأكد من التجهيز قبل ما تتستخدم.
U_SALES=aaaaaaaa-0000-0000-0000-000000000002
pass=0; fail=0; xfail=0
expect() { # name expected_regex sql
  local name="$1" want="$2" sql="$3" out
  out=$(printf '%s\n' "$sql" | "${PSQL[@]}" -f - 2>&1)
  if printf '%s' "$out" | grep -Eq "$want"; then
    echo "PASS  $name"; pass=$((pass+1))
  else
    echo "FAIL  $name  got: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"; fail=$((fail+1))
  fi
}
# مقارنة رقمية: المتوقع بيتحسب من البيانات نفسها، والنتيجة لازم تطابقه بالرقم.
expect_eq() { # name expected actual
  if [ "$2" = "$3" ]; then echo "PASS  $1 ($3)"; pass=$((pass+1));
  else echo "FAIL  $1  متوقع $2 · جه $3"; fail=$((fail+1)); fi
}
payload() { # user -> jsonb من اللوحة (نص)
  printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','%s',true); select public.get_dashboard_overview()::text; rollback;" "$1" | "${PSQL[@]}" -f - 2>&1 | tail -1
}
# T1 موجب: المستخدم المصرّح بياخد لوحته، والشركة اللي اتقرأت ظاهرة، ومفيش بند مكسور.
OUT_A=$(payload "$U_ADMIN")
expect_eq "T1 الشركة اللي اتقرأت = شركة المستخدم" "$TA" "$(printf '%s' "$OUT_A" | grep -o '\"tenant\": {[^}]*}' | grep -o '[0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}' | head -1)"
if printf '%s' "$OUT_A" | grep -q 'customers_count' && printf '%s' "$OUT_A" | grep -q 'integrity'; then
  echo "PASS  T1b اللوحة فيها العدادات وعلامة سلامة البيانات"; pass=$((pass+1))
else echo "FAIL  T1b العدادات أو علامة السلامة ناقصة"; fail=$((fail+1)); fi

# T2 حالة تعارض: بند بيشاور على منتج شركة تانية ⇒ حقول الهامش محجوبة، واللوحة بترجع.
OUT_B=$(printf "begin;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000aa','W2-D1-1','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000aa','99999999-0000-0000-0000-000000000002',1,10,10,'$TA');
set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);
select public.get_dashboard_overview()::text; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1)
expect_eq "T2 الهامش محجوب عند التعارض" '"gross_margin_value": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_value\": [^,]*')"
expect_eq "T2b عدد البنود المكسورة = ١" '"suspect_rows": 1' "$(printf '%s' "$OUT_B" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T2c الكود المحايد ظاهر للمستدعي" '"code": "DASHBOARD_DATA_INCOMPLETE"' "$(printf '%s' "$OUT_B" | grep -o '\"code\": \"[A-Z_]*\"' | head -1)"

# T3 موجب: بند سليم من نفس الشركة ⇒ الهامش رقم مش null، ومفيش علامة نقص.
OUT_C=$(printf "begin;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000bb','W2-D1-2','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000bb','99999999-0000-0000-0000-000000000001',1,10,10,'$TA');
set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);
select public.get_dashboard_overview()::text; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1)
expect_eq "T3 بند سليم ⇒ الهامش رقم" '0' "$(printf '%s' "$OUT_C" | grep -o '\"suspect_rows\": [0-9]*' | grep -o '[0-9]*$')"
if printf '%s' "$OUT_C" | grep -q '"gross_margin_value": null'; then
  echo "FAIL  T3b بند سليم وطلع الهامش null"; fail=$((fail+1))
else echo "PASS  T3b بند سليم والهامش مش null"; pass=$((pass+1)); fi

# T4 عزل رقمي: الشركتين بيشوفوا أرقامهم هم، والأرقام مختلفة.
# بنضيف عميلين لشركة أ (بمعرّفات ثابتة) عشان العددين يبقوا مختلفين فعلًا،
# وإلا الاختبار بيقارن ١ بـ١ ومش بيثبت عزل.
"${PSQL[@]}" -c "insert into public.customers(id,name,tenant_id,is_active) values
  ('55555555-0000-0000-0000-0000000000c1','W2-D1 عميل ١','$TA',true),
  ('55555555-0000-0000-0000-0000000000c2','W2-D1 عميل ٢','$TA',true)
  on conflict (id) do nothing" >/dev/null 2>&1
OUT_A=$(payload "$U_ADMIN")
EXP_A=$("${PSQL[@]}" -c "select count(*) from public.customers where tenant_id='$TA'")
EXP_B=$("${PSQL[@]}" -c "select count(*) from public.customers where tenant_id='$TB'")
GOT_A=$(printf '%s' "$OUT_A" | grep -o '\"customers_count\": [0-9]*' | grep -o '[0-9]*$')
GOT_B=$(printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000001',true); select public.get_dashboard_overview()::text; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1 | grep -o '\"customers_count\": [0-9]*' | grep -o '[0-9]*$')
expect_eq "T4 شركة أ شافت عدد عملائها" "$EXP_A" "$GOT_A"
expect_eq "T4b شركة ب شافت عدد عملائها" "$EXP_B" "$GOT_B"
if [ "$GOT_A" != "$GOT_B" ]; then echo "PASS  T4c الرقمين مختلفين ($GOT_A ≠ $GOT_B)"; pass=$((pass+1));
else echo "FAIL  T4c الرقمين متساويين ($GOT_A) — الاختبار مش بيثبت العزل"; fail=$((fail+1)); fi

# T5 (مراجعة #96، البند ٤) — الشركة وعلامة السلامة لازم يظهروا للمستخدم بلا صلاحية مال.
# **متوقع يفشل دلوقتي**: قايمة السماح في غلاف بوابة المال (#92) بتحجب أي مفتاح جديد
# مش معروف كمفتاح مبلغ، فبتحجب `tenant` و`integrity`. الإصلاح ملك #92 (إضافة المفتاحين
# للقايمة). عشان كده ده XFAIL مش FAIL: مش عيب في الحزمة دي، ومش عايزينه يلوّن الـCI
# على الفرع ده. لما #92 يتصلح، الاختبار هيعدّي لوحده (XPASS) ويبان في السطر.
# الهوية بتتأكد **قبل** الاختبار: مستخدم موجود في user_tenants بدور sales.
SALES_ROWS=$("${PSQL[@]}" -c "select count(*) from public.user_tenants where user_id = '$U_SALES' and role = 'sales'" 2>&1)
if [ "${SALES_ROWS:-}" != "1" ]; then
  echo "FAIL  T5 هوية مستخدم المبيعات ($U_SALES) مش معرّفة بدور sales في التجهيز — الاختبار مابيقيسش تفويض دور المبيعات (رد القاعدة: ${SALES_ROWS:-فاضي})"
  fail=$((fail+1))
else
  KEYS_SALES=$(printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','$U_SALES',true); select string_agg(k,',' order by k) from jsonb_object_keys(public.get_dashboard_overview()) k; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1)
  if printf '%s' "$KEYS_SALES" | grep -q 'tenant' && printf '%s' "$KEYS_SALES" | grep -q 'integrity'; then
    echo "PASS  T5 (XPASS) الشركة وعلامة السلامة ظاهرين لمستخدم بلا صلاحية مال"; pass=$((pass+1))
  else
    echo "XFAIL T5 متوقع يفشل لحد إصلاح #92: مفاتيح السيلز = $KEYS_SALES"; xfail=$((xfail+1))
  fi
fi

echo "== النتيجة: نجح $pass · فشل $fail =="
echo "(XFAIL معروف: $xfail)"
[ "$fail" -eq 0 ]
