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

# T4 عزل رقمي (مراجعة #96: اتشال بالغلط في 20a8c5e2 واترجّع هنا): الشركتين
# بيشوفوا أرقامهم هم، والأرقام مختلفة. بنضيف عميلين لشركة أ (بمعرّفات ثابتة)
# عشان العددين يبقوا مختلفين فعلًا، وإلا الاختبار بيقارن ١ بـ١ ومش بيثبت عزل.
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

# ---------------------------------------------------------------------------
# (مراجعة #96، البند ٢) حالات الهامش. كل حالة جوه معاملة بترجع، فالحالة الأساسية
# اللي بيتقاس عليها هي نفسها في كل مرة: فاتورة **معتمدة** في الشهر الحالي ببند سليم.
# التسميات: T2/T2b/T2c = داخل النافذة ومعتمد ⇒ حجب · T7a = خارج النافذة ⇒ الهامش
# بنفس قيمته بالحرف · T7b/T7c = داخل النافذة **وغير معتمد** ⇒ الهامش يظهر.
# ---------------------------------------------------------------------------
probe() { # extra_sql -> jsonb (admin)
  printf "begin;\n%s\nset local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);\nselect public.get_dashboard_overview()::text; rollback;" "$1" | "${PSQL[@]}" -f - 2>&1 | tail -1
}
margin_of() { printf '%s' "$1" | grep -o '"gross_margin_value": [^,}]*'; }
CLEAN="insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000d1','W2-D1-C','paid','approved','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000d1','99999999-0000-0000-0000-000000000001',1,10,10,'$TA');"
suspect() { # id created_at status approval -> sql
  printf "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('%s','%s','%s','%s','$TA',10,10,'88888888-0000-0000-0000-000000000001', %s);\ninsert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'%s','99999999-0000-0000-0000-000000000002',1,10,10,'$TA');" \
    "$1" "W2-D1-$2" "$3" "$4" "$5" "$1"
}

# T3 موجب (تحكم): بند سليم ومعتمد ⇒ الهامش رقم، ومفيش علامة نقص. وده الأساس اللي
# بيتقاس عليه باقي الحالات.
OUT_C=$(probe "$CLEAN")
expect_eq "T3 بند سليم ⇒ الهامش رقم" '0' "$(printf '%s' "$OUT_C" | grep -o '\"suspect_rows\": [0-9]*' | grep -o '[0-9]*$')"
if printf '%s' "$OUT_C" | grep -q '"gross_margin_value": null'; then
  echo "FAIL  T3b بند سليم وطلع الهامش null"; fail=$((fail+1))
else echo "PASS  T3b بند سليم والهامش مش null"; pass=$((pass+1)); fi
BASE_MARGIN=$(margin_of "$OUT_C")
if [ -z "$BASE_MARGIN" ]; then
  echo "FAIL  T3c مفيش مفتاح gross_margin_value في الرد"; fail=$((fail+1))
else echo "PASS  T3c الهامش ظاهر كقيمة: $BASE_MARGIN"; pass=$((pass+1)); fi
# (مراجعة #96) مش بس المفاتيح بتوصل: **الرقم نفسه صح** لمستخدم عنده صلاحية مال.
# الصف اللي أدخلناه: كمية ١ × (سعر ١٠ − تكلفة ٠) = ١٠.٠٠.
expect_eq "T3d قيمة الهامش = ١٠.٠٠ لصف أدخلناه إحنا" '"gross_margin_value": 10.00' "$BASE_MARGIN"

# T2 داخل النافذة ومعتمد ⇒ حجب كامل للحقول (مع بقاء اللوحة).
OUT_B=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d2' S 'paid' 'approved' 'now()')")
expect_eq "T2 الهامش محجوب عند التعارض داخل الشهر" '"gross_margin_value": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_value\": [^,}]*')"
expect_eq "T2b عدد البنود المكسورة = ١" '"suspect_rows": 1' "$(printf '%s' "$OUT_B" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T2c الكود المحايد ظاهر للمستدعي" '"code": "DASHBOARD_DATA_INCOMPLETE"' "$(printf '%s' "$OUT_B" | grep -o '\"code\": \"[A-Z_]*\"' | head -1)"

# T7a خارج النافذة (قبل شهرين) ومعتمد ⇒ **قيمة** الهامش زي الأساس بالحرف، والمفتاح موجود.
OUT_OLD=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d3' O 'paid' 'approved' "now() - interval '2 months'")")
expect_eq "T7a صف قديم خارج الشهر ⇒ مفيش حجب" '"suspect_rows": 0' "$(printf '%s' "$OUT_OLD" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T7a2 قيمة الهامش ما اتغيّرتش بسبب صف قديم" "$BASE_MARGIN" "$(margin_of "$OUT_OLD")"
if printf '%s' "$OUT_OLD" | grep -q '"gross_margin_value":'; then
  echo "PASS  T7a3 مفتاح الهامش موجود في الرد"; pass=$((pass+1))
else echo "FAIL  T7a3 مفتاح الهامش غايب"; fail=$((fail+1)); fi

# T7b داخل النافذة **وغير معتمد** ⇒ الهامش يظهر (الفحص على نفس مجموعة صفوف الهامش).
OUT_PEND=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d4' P 'pending' 'pending' 'now()')")
expect_eq "T7b صف غير معتمد داخل الشهر ⇒ مفيش حجب" '"suspect_rows": 0' "$(printf '%s' "$OUT_PEND" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T7c قيمة الهامش ظاهرة زي الأساس" "$BASE_MARGIN" "$(margin_of "$OUT_PEND")"

# T8 (مراجعة #96) ثغرة المقام: بند لشركة تانية **مش** داخل الهامش ولا الفحص (لأن
# الاتنين بيشترطوا ii.tenant_id = v_tenant)، لكن إجمالي فاتورته **داخل مقام النسبة**
# (mtd_revenue). القرار (٣١ ديسمبر): **نعلّمها** بنفس علامة الاتساق بدل ما نسيب
# نسبة بتقارن مجموعتين مختلفتين تبان رقم عادي. الحساب نفسه ما اتلمسش.
OUT_DEN=$(probe "$CLEAN
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000e1','W2-D1-DEN','paid','approved','$TA',100,100,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000e1','99999999-0000-0000-0000-000000000001',1,100,100,'$TB');")
expect_eq "T8a بند شركة تانية مش بيتحسب مشتبهًا" '"suspect_rows": 0' "$(printf '%s' "$OUT_DEN" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T8b الهامش من صفوف شركتنا بس" '"gross_margin_value": 10.00' "$(margin_of "$OUT_DEN")"
expect_eq "T8c النسبة محجوبة (البسط والمقام من مجموعتين)" '"gross_margin_pct": null' "$(printf '%s' "$OUT_DEN" | grep -o '\"gross_margin_pct\": [^,}]*')"
expect_eq "T8d الكود نفسه بيعلّم الحالة" '"code": "DASHBOARD_DATA_INCOMPLETE"' "$(printf '%s' "$OUT_DEN" | grep -o '\"code\": \"[A-Z_]*\"' | head -1)"
PF=$(printf '%s' "$OUT_DEN" | grep -o '\"partial_fields\": \[[^]]*\]')
if printf '%s' "$PF" | grep -q 'gross_margin_pct' && ! printf '%s' "$PF" | grep -q 'gross_margin_value'; then
  echo "PASS  T8e partial_fields بيسمّي النسبة بس مش الهامش: $PF"; pass=$((pass+1))
else echo "FAIL  T8e partial_fields مش مضبوط: $PF"; fail=$((fail+1)); fi

# T9 (مراجعة #96) تكلفة معروفة: الصنف '...0003' تكلفته ٤. ١ × (١٠ − ٤) = ٦.٠٠.
# مع T3d (صنف تكلفته NULL ⇒ ١٠.٠٠) الاتنين بيفرّقوا بين «تكلفة مش معروفة اتحسبت صفر»
# و«تكلفة صفر فعلًا».
OUT_COST=$(probe "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000e2','W2-D1-K','paid','approved','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000e2','99999999-0000-0000-0000-000000000003',1,10,10,'$TA');")
expect_eq "T9 تكلفة معروفة (٤) ⇒ الهامش ٦.٠٠" '"gross_margin_value": 6.00' "$(margin_of "$OUT_COST")"

# T10 (مراجعة #96) سطر اللوج مش مكرر: نداءين في نفس المعاملة ⇒ سطر واحد.
# القياس على stderr بتاع psql بعد ما نرفع client_min_messages لـlog.
LOG_OUT=$(printf "begin;\nset local client_min_messages to log;\n%s\n%s\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','$U_ADMIN',true);\nselect public.get_dashboard_overview();\nselect public.get_dashboard_overview();\nrollback;" "$CLEAN" "$(suspect '33333333-0000-0000-0000-0000000000e3' L 'paid' 'approved' 'now()')" | "${PSQL[@]}" -f - 2>&1)
LOG_LINES=$(printf '%s' "$LOG_OUT" | grep -c 'DASHBOARD_DATA_INCOMPLETE')
expect_eq "T10 نداءان في معاملة واحدة ⇒ سطر لوج واحد" "1" "$LOG_LINES"

# T11 حدود النافذة والمجموعة:
# T11a أول لحظة في الشهر (date_trunc) **داخل** النافذة.
OUT_BOM=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000e4' B 'paid' 'approved' "date_trunc('month', now())")")
expect_eq "T11a أول الشهر داخل النافذة" '"suspect_rows": 1' "$(printf '%s' "$OUT_BOM" | grep -o '\"suspect_rows\": [0-9]*')"
# T11b معتمد + غير معتمد في نفس الشهر ⇒ العدّ ١ (المعتمد بس).
OUT_MIX=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000e5' M 'paid' 'approved' 'now()')
$(suspect '33333333-0000-0000-0000-0000000000e6' N 'pending' 'pending' 'now()')")
expect_eq "T11b معتمد + غير معتمد ⇒ العدّ ١" '"suspect_rows": 1' "$(printf '%s' "$OUT_MIX" | grep -o '\"suspect_rows\": [0-9]*')"
# T11c صف مشتبه في شركة ب مايأثرش على لوحة شركة أ.
OUT_OTHER=$(probe "$CLEAN
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000e7','W2-D1-B','paid','approved','$TB',10,10,'88888888-0000-0000-0000-000000000002');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000e7','99999999-0000-0000-0000-000000000001',1,10,10,'$TB');")
expect_eq "T11c صف شركة ب مايأثرش على شركة أ" '"suspect_rows": 0' "$(printf '%s' "$OUT_OTHER" | grep -o '\"suspect_rows\": [0-9]*')"

# T12 القيم والكود منفصلين: في حالة الحجب النسبة كمان null، والكود في مكانه،
# والشركة لسه ظاهرة (العلامة مش بديل عن البيانات).
expect_eq "T12a النسبة null مع الهامش" '"gross_margin_pct": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_pct\": [^,}]*')"
if printf '%s' "$OUT_B" | grep -q '"tenant"' && printf '%s' "$OUT_B" | grep -q 'DASHBOARD_DATA_INCOMPLETE'; then
  echo "PASS  T12b الشركة ظاهرة والكود في مكانه"; pass=$((pass+1))
else echo "FAIL  T12b الشركة أو الكود ناقص في حالة الحجب"; fail=$((fail+1)); fi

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
