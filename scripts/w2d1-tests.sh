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
pass=0; fail=0; skip=0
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

# T7 (مراجعة #96، قرار منتج ٣١ ديسمبر) — نافذة فحص الاتساق = نافذة المؤشر (الشهر الحالي).
# صف غير متسق **خارج** الشهر ⇒ الهامش يظهر. صف غير متسق **داخل** الشهر ⇒ يتحجب.
# الاتنين على نفس البيانات، والفرق الوحيد هو تاريخ الفاتورة.
probe_row() { # created_at_expression -> jsonb
  printf "begin;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('33333333-0000-0000-0000-0000000000cc','W2-D1-7','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001', $1);
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000cc','99999999-0000-0000-0000-000000000002',1,10,10,'$TA');
set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);
select public.get_dashboard_overview()::text; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1
}
OUT_OLD=$(probe_row "now() - interval '2 months'")
expect_eq "T7a صف غير متسق خارج الشهر ⇒ مفيش حجب" '"suspect_rows": 0' "$(printf '%s' "$OUT_OLD" | grep -o '\"suspect_rows\": [0-9]*')"
if printf '%s' "$OUT_OLD" | grep -q '"gross_margin_value": null'; then
  echo "FAIL  T7a صف قديم حجب الهامش الحالي"; fail=$((fail+1))
else echo "PASS  T7a صف قديم خارج الشهر والهامش ظاهر"; pass=$((pass+1)); fi
OUT_NEW=$(probe_row "now()")
expect_eq "T7b صف غير متسق داخل الشهر ⇒ حجب" '"suspect_rows": 1' "$(printf '%s' "$OUT_NEW" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T7c الهامش محجوب جوه النافذة" '"gross_margin_value": null' "$(printf '%s' "$OUT_NEW" | grep -o '\"gross_margin_value\": [^,]*')"

# (مراجعة #96) وضع القاعدة: هل الدالة العامة غلاف بوابة مال؟
# على أساس بلا غلاف (main) قايمة السماح مش في المسار خالص، فأي اختبار بيتحقق من
# مفاتيح الرد لمستخدم بلا صلاحية مال بيمر **بلا ما يقيس حاجة** — نجاح فاضي.
# عشان كده T5 وT6 بيتخطوا صراحة في الوضع ده بدل ما ينجحوا.
PUB='public.get_dashboard_overview()'
PUB_DEF=$("${PSQL[@]}" -c "select pg_get_functiondef('$PUB'::regprocedure)")
if printf '%s' "$PUB_DEF" | grep -q '_money_impl_get_dashboard_overview'; then GATE=1; else GATE=0; fi
echo "MODE  بوابة المال على القاعدة دي: $([ "$GATE" = "1" ] && echo 'غلاف' || echo 'مفيش غلاف')"
# سطر للآلة: الجوب بيحسب منه العدد المتوقع بدل ملف ثابت بيفضل قديم.
echo "GATE=$GATE"

# T5 (مراجعة #96، البند ٤) — الشركة وعلامة السلامة لازم يظهروا للمستخدم بلا صلاحية مال.
# قايمة السماح في غلاف بوابة المال (#99، اللي كان #92) بتحجب أي مفتاح جديد مش معروف
# كمفتاح مبلغ. الاختبار بيقيس إن `tenant` و`integrity` بيعدّوا من البوابة.
# **مالوش هدف على قاعدة بلا غلاف** (main النهارده) — بيتخطى صراحة، مش بينجح فاضي.
# الهوية بتتأكد **قبل** الاختبار: مستخدم موجود في user_tenants بدور sales.
SALES_ROWS=$("${PSQL[@]}" -c "select count(*) from public.user_tenants where user_id = '$U_SALES' and role = 'sales'" 2>&1)
if [ "$GATE" = "0" ]; then
  echo "SKIP  T5 (وضع بلا بوابة) قايمة السماح مش في المسار — نجاح هنا فاضي مش دليل"
  skip=$((skip+1))
elif [ "${SALES_ROWS:-}" != "1" ]; then
  echo "FAIL  T5 هوية مستخدم المبيعات ($U_SALES) مش معرّفة بدور sales في التجهيز — الاختبار مابيقيسش تفويض دور المبيعات (رد القاعدة: ${SALES_ROWS:-فاضي})"
  fail=$((fail+1))
else
  KEYS_SALES=$(printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','$U_SALES',true); select string_agg(k,',' order by k) from jsonb_object_keys(public.get_dashboard_overview()) k; rollback;" | "${PSQL[@]}" -f - 2>&1 | tail -1)
  if printf '%s' "$KEYS_SALES" | grep -q 'tenant' && printf '%s' "$KEYS_SALES" | grep -q 'integrity'; then
    echo "PASS  T5 الشركة وعلامة السلامة ظاهرين لمستخدم بلا صلاحية مال (عبر بوابة المال)"; pass=$((pass+1))
  else
    echo "FAIL  T5 بوابة المال بتحجب الشركة/علامة السلامة عن مستخدم بلا صلاحية مال: مفاتيح = $KEYS_SALES"; fail=$((fail+1))
  fi
fi

# T6 (مراجعة #96، المانع ٢) — إثبات سلوكي إن الغلاف بينادي الجسم الداخلي.
# الفحص النصي (regex على التعريف) بيثبت النص مش النداء؛ ده بيقيس النداء نفسه.
# وضعين: على main بلا غلاف مفيش هدف للفحص ⇒ SKIP معروف (مش PASS).
# في وضع الغلاف ⇒ PASS، والغياب أو عدم النداء ⇒ FAIL.
# النداء بيتم بأدمن: بوابة المال بترفض مستخدم بلا صلاحية مبالغ قبل الجسم،
# فالفحص كان هيفشل لسبب مالوش علاقة بالغلاف.
IMPL='public._money_impl_get_dashboard_overview()'
def_md5() { "${PSQL[@]}" -c "select coalesce(md5(pg_get_functiondef(to_regprocedure('$1'))),'NULL')"; }
acl_snapshot() { "${PSQL[@]}" -c "select coalesce(string_agg(x, '|' order by x),'NULL') from (select p.oid::regprocedure::text || ':' || coalesce(array_to_string(p.proacl, ','), 'NULL') as x from pg_proc p where p.oid in (to_regprocedure('$PUB'), to_regprocedure('$IMPL'))) s"; }
if [ "$GATE" = "0" ]; then
  echo "SKIP  T6 (وضع بلا غلاف) الدالة العامة مش غلاف على القاعدة دي — الفحص السلوكي مالوش هدف، ومش دليل على الغلاف"
  skip=$((skip+1))
else
  ACL_BEFORE=$(acl_snapshot)
  IMPL_BEFORE=$(def_md5 "$IMPL")
  PUB_BEFORE=$(def_md5 "$PUB")
  PROBE_OUT=$(psql "$DB" -X -q -tA -v ON_ERROR_STOP=1 -v uid="$U_ADMIN" -f scripts/w2d1-wrapper-probe.sql 2>&1)
  # المنح والتعريفات بتتقري بعد الفحص في كل الحالات — النجاح مش بيفترض إن التراجع شغّل،
  # بيثبت إن الحالة رجعت (منح + تعريف + غلاف).
  ACL_AFTER=$(acl_snapshot)
  IMPL_AFTER=$(def_md5 "$IMPL")
  PUB_AFTER=$(def_md5 "$PUB")
  if printf '%s' "$PROBE_OUT" | grep -q 'W2D1_PROBE_OK'; then
    if [ "$ACL_AFTER" != "$ACL_BEFORE" ]; then
      echo "FAIL  T6b المنح ما رجعتش زي ما كانت بعد التراجع: قبل=$ACL_BEFORE · بعد=$ACL_AFTER"; fail=$((fail+1))
    elif [ "$IMPL_AFTER" != "$IMPL_BEFORE" ] || [ "$PUB_AFTER" != "$PUB_BEFORE" ]; then
      echo "FAIL  T6b التعريف ما رجعش زي ما كان بعد التراجع (impl: $IMPL_BEFORE→$IMPL_AFTER · pub: $PUB_BEFORE→$PUB_AFTER)"; fail=$((fail+1))
    else
      echo "PASS  T6 الغلاف بينادي الجسم الداخلي (سلوكي)، والتراجع رجّع التعريف والمنح"; pass=$((pass+1))
    fi
  elif printf '%s' "$PROBE_OUT" | grep -q 'W2D1_PROBE_NO_IMPL_CALL'; then
    echo "FAIL  T6 النداء العام ما وصلش للجسم الداخلي — الغلاف شكله صح وبينادي حاجة تانية"; fail=$((fail+1))
  else
    echo "FAIL  T6 الفحص السلوكي ما كملش: $(printf '%s' "$PROBE_OUT" | tr '\n' ' ' | cut -c1-240)"; fail=$((fail+1))
  fi
fi

# SKIP بيتحسب في عدّاد لوحده ومابيدخلش عدّاد النجاح أبدًا.
echo "== النتيجة: نجح $pass · فشل $fail · متخطي $skip =="
[ "$fail" -eq 0 ]
