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
# تأكيد على نص جاهز (مش على استعلام): نفس عدّاد النجاح/الفشل.
expect_out() { # name expected_regex text
  if printf '%s' "$3" | grep -Eq "$2"; then echo "PASS  $1"; pass=$((pass+1));
  else echo "FAIL  $1  got: $(printf '%s' "$3" | tr '\n' ' ' | cut -c1-200)"; fail=$((fail+1)); fi
}
payload() { # user -> jsonb من اللوحة (نص)
  printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','%s',true); select public.get_dashboard_overview()::text; rollback;" "$1" | "${PSQL[@]}" -f - 2>&1 | tail -1
}
# T1 موجب: المستخدم المصرّح بياخد لوحته، والشركة اللي اتقرأت ظاهرة، ومفيش بند مكسور.
OUT_A=$(payload "$U_ADMIN")
expect_eq "T1 الشركة اللي اتقرأت = شركة المستخدم" "$TA" "$(printf '%s' "$OUT_A" | grep -o '\"tenant\": {[^}]*}' | grep -o '[0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}' | head -1)"
expect_out "T1b اللوحة فيها العدادات وعلامة سلامة البيانات" 'integrity.*customers_count|customers_count.*integrity' "$OUT_A"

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
expect_eq "T4c الرقمين مختلفين (عزل مقيس مش مفترض)" 'different' "$([ "$GOT_A" != "$GOT_B" ] && echo different || echo same)"

# ---------------------------------------------------------------------------
# (مراجعة #96، البند ٢) حالات الهامش. كل حالة جوه معاملة بترجع، فالحالة الأساسية
# اللي بيتقاس عليها هي نفسها في كل مرة: فاتورة **معتمدة** في الشهر الحالي ببند سليم.
# التسميات: T2/T2b/T2c = داخل النافذة ومعتمد ⇒ حجب · T7a = خارج النافذة ⇒ الهامش
# بنفس قيمته بالحرف · T7b/T7c = داخل النافذة **وغير معتمد** ⇒ الهامش يظهر.
# ---------------------------------------------------------------------------
probe() { # extra_sql -> jsonb (admin)
  # الهوية قبل الإدخال: حارس اعتماد الفاتورة بيرفض اعتمادًا بلا هوية مستخدم
  # (`APPROVAL_PERMISSION_REQUIRED`)، فبنحط الـclaim كـpostgres قبل البنود.
  printf "begin;\nselect set_config('request.jwt.claim.sub','$U_ADMIN',true);\n%s\nset local role authenticated;\nselect public.get_dashboard_overview()::text; rollback;" "$1" | "${PSQL[@]}" -f - 2>&1 | tail -1
}
margin_of() { printf '%s' "$1" | grep -o '"gross_margin_value": [^,}]*'; }
# ترتيب الإدخال زي التطبيق: فاتورة pending ← البنود ← الاعتماد.
# الاعتماد المباشر على الإدخال مرفوض بحارس الصلاحية، وتعديل بند بعد الاعتماد
# بيرجّع الاعتماد (`trg_reset_approval_on_edit`) — فالاتنين لازم ييجوا قبل الاعتماد.
mk_invoice() { # id number product price created [approve] [inv_tenant] [item_tenant]
  local id="$1" num="$2" prod="$3" price="$4" created="$5" approve="${6:-1}"
  local itenant="${7:-$TA}"
  local itemtenant="${8:-$itenant}"
  printf "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('%s','%s','pending','pending','%s',%s,%s,'88888888-0000-0000-0000-000000000001',%s);\n" "$id" "$num" "$itenant" "$price" "$price" "$created"
  printf "insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'%s','%s',1,%s,%s,'%s');\n" "$id" "$prod" "$price" "$price" "$itemtenant"
  if [ "$approve" = "1" ]; then
    printf "update public.invoices set approval_status='approved', status='approved' where id='%s';\n" "$id"
  fi
}
CLEAN="$(mk_invoice '33333333-0000-0000-0000-0000000000d1' 'W2-D1-C' '99999999-0000-0000-0000-000000000001' 10 'now()')"
suspect() { # id tag created [approve]
  mk_invoice "$1" "W2-D1-$2" '99999999-0000-0000-0000-000000000002' 10 "$3" "${4:-1}"
}

# T3 موجب (تحكم): بند سليم ومعتمد ⇒ الهامش رقم، ومفيش علامة نقص. وده الأساس اللي
# بيتقاس عليه باقي الحالات.
OUT_C=$(probe "$CLEAN")
expect_eq "T3 بند سليم ⇒ الهامش رقم" '0' "$(printf '%s' "$OUT_C" | grep -o '\"suspect_rows\": [0-9]*' | grep -o '[0-9]*$')"
expect_eq "T3b بند سليم والهامش مش null" '0' "$(printf '%s' "$OUT_C" | grep -c '"gross_margin_value": null')"
BASE_MARGIN=$(margin_of "$OUT_C")
expect_eq "T3c الهامش ظاهر كقيمة" 'present' "$([ -n "$BASE_MARGIN" ] && echo present || echo missing)"
# (مراجعة #96) مش بس المفاتيح بتوصل: **الرقم نفسه صح** لمستخدم عنده صلاحية مال.
# الصف اللي أدخلناه: كمية ١ × (سعر ١٠ − تكلفة ٠) = ١٠.٠٠.
expect_eq "T3d قيمة الهامش = ١٠.٠٠ لصف أدخلناه إحنا" '"gross_margin_value": 10.00' "$BASE_MARGIN"

# T2 داخل النافذة ومعتمد ⇒ حجب كامل للحقول (مع بقاء اللوحة).
OUT_B=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d2' S 'now()')")
expect_eq "T2 الهامش محجوب عند التعارض داخل الشهر" '"gross_margin_value": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_value\": [^,}]*')"
expect_eq "T2b عدد البنود المكسورة = ١" '"suspect_rows": 1' "$(printf '%s' "$OUT_B" | grep -o '\"suspect_rows\": [0-9]*')"
# T17 (مراجعة 101) البنود غير الصالحة للحساب: العدّاد بيفضل صح (بنود فعلية)، والحالة
# متعلَّمة بـ`suspect_rows` — مش صفر ومش «مفيش بنود». الحالة دي = CLEAN + صف مشتبه ⇒ ٢ بنود.
expect_eq "T17 عدّاد بنود الشهر بيفضل صح في حالة الحجب" '"margin_rows": 2' "$(printf '%s' "$OUT_B" | grep -o '\"margin_rows\": [0-9]*')"
expect_eq "T2c الكود المحايد ظاهر للمستدعي" '"code": "DASHBOARD_DATA_INCOMPLETE"' "$(printf '%s' "$OUT_B" | grep -o '\"code\": \"[A-Z_]*\"' | head -1)"

# T7a خارج النافذة (قبل شهرين) ومعتمد ⇒ **قيمة** الهامش زي الأساس بالحرف، والمفتاح موجود.
OUT_OLD=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d3' O "now() - interval '2 months'")")
expect_eq "T7a صف قديم خارج الشهر ⇒ مفيش حجب" '"suspect_rows": 0' "$(printf '%s' "$OUT_OLD" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T7a2 قيمة الهامش ما اتغيّرتش بسبب صف قديم" "$BASE_MARGIN" "$(margin_of "$OUT_OLD")"
expect_eq "T7a3 مفتاح الهامش موجود في الرد" '1' "$(printf '%s' "$OUT_OLD" | grep -c '"gross_margin_value":')"

# T7b داخل النافذة **وغير معتمد** ⇒ الهامش يظهر (الفحص على نفس مجموعة صفوف الهامش).
OUT_PEND=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000d4' P 'now()' 0)")
expect_eq "T7b صف غير معتمد داخل الشهر ⇒ مفيش حجب" '"suspect_rows": 0' "$(printf '%s' "$OUT_PEND" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T7c قيمة الهامش ظاهرة زي الأساس" "$BASE_MARGIN" "$(margin_of "$OUT_PEND")"

# T8 (مراجعة #101، البند ٥) أساس واحد: فاتورة إجماليها (١٠٠) مش أساس بنودها لشركتنا
# (بندها من شركة تانية) — النسبة بتتحسب على إيراد البنود، مش على إجمالي الفواتير،
# فمفيش نسبة من مجموعتين. الفرق بينهم بيتعدّ في `basis_rows` بدل ما يتخبى.
OUT_DEN=$(probe "$CLEAN
$(mk_invoice '33333333-0000-0000-0000-0000000000e1' 'W2-D1-DEN' '99999999-0000-0000-0000-000000000001' 100 'now()' 1 "$TA" "$TB")")
expect_eq "T8a بند شركة تانية مش بيتحسب مشتبهًا" '"suspect_rows": 0' "$(printf '%s' "$OUT_DEN" | grep -o '\"suspect_rows\": [0-9]*')"
expect_eq "T8b الهامش من صفوف شركتنا بس" '"gross_margin_value": 10.00' "$(margin_of "$OUT_DEN")"
expect_eq "T8c النسبة على إيراد البنود (١٠) مش إجمالي الفاتورة (١١٠)" '"gross_margin_pct": 100.0' "$(printf '%s' "$OUT_DEN" | grep -o '\"gross_margin_pct\": [^,}]*')"
expect_eq "T8d الفاتورة اللي إجماليها مش أساس بنودها بتتعدّ" '"basis_rows": 1' "$(printf '%s' "$OUT_DEN" | grep -o '\"basis_rows\": [0-9]*')"
expect_eq "T8e الأساس مذكور في الرد" '"margin_basis": "line_items"' "$(printf '%s' "$OUT_DEN" | grep -o '\"margin_basis\": \"[a-z_]*\"')"

# T9 (مراجعة #96) تكلفة معروفة: الصنف '...0003' تكلفته ٤. ١ × (١٠ − ٤) = ٦.٠٠.
# مع T3d (صنف تكلفته NULL ⇒ ١٠.٠٠) الاتنين بيفرّقوا بين «تكلفة مش معروفة اتحسبت صفر»
# و«تكلفة صفر فعلًا».
OUT_COST=$(probe "$(mk_invoice '33333333-0000-0000-0000-0000000000e2' 'W2-D1-K' '99999999-0000-0000-0000-000000000003' 10 'now()')")
expect_eq "T9 تكلفة معروفة (٤) ⇒ الهامش ٦.٠٠" '"gross_margin_value": 6.00' "$(margin_of "$OUT_COST")"
# (مراجعة #101، البند ٨) التكلفة المجهولة معلَّمة: الصف اللي تكلفته NULL بيتعدّ في
# `unknown_cost_rows`، والهامش بيبقى **تقديري** (`estimated_fields`)، مش رقم كامل.
expect_eq "T9b تكلفة معروفة ⇒ صفر صفوف تكلفتها مجهولة" '"unknown_cost_rows": 0' "$(printf '%s' "$OUT_COST" | grep -o '\"unknown_cost_rows\": [0-9]*')"
expect_eq "T9c تكلفة معروفة ⇒ مفيش حقل تقديري" '"estimated_fields": []' "$(printf '%s' "$OUT_COST" | grep -o '\"estimated_fields\": \[[^]]*\]')"
expect_eq "T9d التكلفة المجهولة في الحالة الأساسية = ١" '"unknown_cost_rows": 1' "$(printf '%s' "$OUT_C" | grep -o '\"unknown_cost_rows\": [0-9]*')"
expect_eq "T9e الهامش اللي فيه تكلفة مجهولة متعلَّم كتقديري" '"estimated_fields": ["gross_margin_value"]' "$(printf '%s' "$OUT_C" | grep -o '\"estimated_fields\": \[[^]]*\]')"

# T15 (مراجعة 101) شهر بلا بنود مش هامش صفر: الحقلين بيتحجبوا، والرد بيقول
# `margin_rows = 0` — الصفر الحقيقي ليه بنود، وغياب البنود مش رقم.
OUT_EMPTY=$(probe "")
expect_eq "T15 شهر بلا بنود ⇒ الهامش محجوب مش صفر" '"gross_margin_value": null' "$(margin_of "$OUT_EMPTY")"
expect_eq "T15b النسبة محجوبة كمان" '"gross_margin_pct": null' "$(printf '%s' "$OUT_EMPTY" | grep -o '\"gross_margin_pct\": [^,}]*')"
expect_eq "T15c عدد بنود الشهر = ٠ في الرد" '"margin_rows": 0' "$(printf '%s' "$OUT_EMPTY" | grep -o '\"margin_rows\": [0-9]*')"
expect_eq "T15d الحقلين مذكورين كمتخطّيين" '"partial_fields": ["gross_margin_value", "gross_margin_pct"]' "$(printf '%s' "$OUT_EMPTY" | grep -o '\"partial_fields\": \[[^]]*\]')"

# T16 (مراجعة 101) بند بلا منتج: الشيّمة نفسها بتمنع الحالة — `invoice_items.product_id`
# عمود NOT NULL — فالسطر اللي مالوش منتج مش قابل للتكوين. اللي بيفضل قابل للحصول هو
# منتج **مش موجود لشركتنا** (وده مسار المشتبه المحجوب، T2) أو صنف تكلفته مش مسجلة
# (T9d). عدّاد التكلفة المجهولة بيغطي الاتنين: شرطه `p.cost_price IS NULL`، وده صحيح
# كمان لما p.id فاضي — مش بس لما الصنف موجود وتكلفته ناقصة.
NOPROD_NULLABLE=$("${PSQL[@]}" -c "select is_nullable from information_schema.columns where table_schema='public' and table_name='invoice_items' and column_name='product_id'")
expect_eq "T16 الشيّمة بتمنع بند بلا منتج (product_id NOT NULL)" 'NO' "$NOPROD_NULLABLE"

# T10 (مراجعة #96) سطر اللوج مش مكرر: نداءين في نفس المعاملة ⇒ سطر واحد.
# القياس على stderr بتاع psql بعد ما نرفع client_min_messages لـlog.
LOG_OUT=$(printf "begin;\nset local client_min_messages to log;\nselect set_config('request.jwt.claim.sub','$U_ADMIN',true);\n%s\n%s\nset local role authenticated;\nselect public.get_dashboard_overview();\nselect public.get_dashboard_overview();\nrollback;" "$CLEAN" "$(suspect '33333333-0000-0000-0000-0000000000e3' L 'now()')" | "${PSQL[@]}" -f - 2>&1)
# بنعدّ سطور الـLOG بس: الكود نفسه بيظهر في الرد مرتين (نداءين)، فالعدّ الخام بيخلط
# بين سطر اللوج والحمولة.
LOG_LINES=$(printf '%s' "$LOG_OUT" | grep -c 'LOG:  DASHBOARD_INTEGRITY')
expect_eq "T10 نداءان في معاملة واحدة ⇒ سطر لوج واحد" "1" "$LOG_LINES"

# T11 حدود النافذة والمجموعة:
# T11a أول لحظة في الشهر (date_trunc) **داخل** النافذة.
OUT_BOM=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000e4' B "date_trunc('month', now())")")
expect_eq "T11a أول الشهر داخل النافذة" '"suspect_rows": 1' "$(printf '%s' "$OUT_BOM" | grep -o '\"suspect_rows\": [0-9]*')"
# T11b معتمد + غير معتمد في نفس الشهر ⇒ العدّ ١ (المعتمد بس).
OUT_MIX=$(probe "$CLEAN
$(suspect '33333333-0000-0000-0000-0000000000e5' M 'now()')
$(suspect '33333333-0000-0000-0000-0000000000e6' N 'now()' 0)")
expect_eq "T11b معتمد + غير معتمد ⇒ العدّ ١" '"suspect_rows": 1' "$(printf '%s' "$OUT_MIX" | grep -o '\"suspect_rows\": [0-9]*')"
# T11c صف مشتبه في شركة ب مايأثرش على لوحة شركة أ.
OUT_OTHER=$(probe "$CLEAN
$(mk_invoice '33333333-0000-0000-0000-0000000000e7' 'W2-D1-B' '99999999-0000-0000-0000-000000000001' 10 'now()' 1 "$TB" "$TB")")
expect_eq "T11c صف شركة ب مايأثرش على شركة أ" '"suspect_rows": 0' "$(printf '%s' "$OUT_OTHER" | grep -o '\"suspect_rows\": [0-9]*')"

# T12 القيم والكود منفصلين: في حالة الحجب النسبة كمان null، والكود في مكانه،
# والشركة لسه ظاهرة (العلامة مش بديل عن البيانات).
expect_eq "T12a النسبة null مع الهامش" '"gross_margin_pct": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_pct\": [^,}]*')"
expect_out "T12b الشركة ظاهرة والكود في مكانه" 'DASHBOARD_DATA_INCOMPLETE' "$(printf '%s' "$OUT_B" | grep -o '\"tenant\": {[^}]*}.*DASHBOARD_DATA_INCOMPLETE')"

# T13 (مراجعة #101، البند ٣ و٩) العضوية بلا عضوية افتراضية: القاعدة نفسها بتمنعها.
# `trg_user_tenants_single_company` بيحوّل `is_default` لـtrue على كل إدخال، وكل
# مستخدم في شركة واحدة. يعني الحالة اللي المرجع الجديد بيرفضها (is_default = true)
# مش قابلة للتكوين من المسار العادي — وده مقيس على القاعدة مش مفترض.
NODEF_INVARIANT=$("${PSQL[@]}" -c "select count(*) from public.user_tenants where is_default is not true")
expect_eq "T13 كل العضويات في القاعدة محدَّدة كافتراضية" '0' "$NODEF_INVARIANT"

# T13b/T13c (مراجعة 101) الحالة القصوى في **معاملة واحدة**: نكتب العضوية بلا افتراضية
# (بتخطي المشغّل، زي استرجاع نسخة قديمة)، ونقرا الصف، وننده اللوحة، وكل ده قبل الرجوع —
# فإثبات الحالة وقياس الرد على نفس الحالة بالظبط، مش على حالتين متشابهتين.
NODEF_SETUP="begin;
set local session_replication_role = replica;
insert into public.profiles(id,full_name,is_active) values ('dddddddd-0000-0000-0000-000000000001','W2 NoDefault',true) on conflict (id) do nothing;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values ('dddddddd-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',false);
set local session_replication_role = origin;"
NODEF_OUT=$(printf "%s\nselect 'ROW=' || count(*) from public.user_tenants where user_id='dddddddd-0000-0000-0000-000000000001' and is_default = false;\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','dddddddd-0000-0000-0000-000000000001',true);\nselect 'DASH=' || public.get_dashboard_overview()::text;\nrollback;" "$NODEF_SETUP" | "${PSQL[@]}" -f - 2>&1)
expect_out "T13b العضوية اتكتبت بلا افتراضية فعلًا (نفس المعاملة)" 'ROW=1' "$NODEF_OUT"
expect_out "T13c عضوية بلا افتراضية ⇒ no_tenant" '"error": "no_tenant"' "$NODEF_OUT"

# T13d (مراجعة 101) **غياب العضوية خالص** حالة تانية: الرد برضه `no_tenant`، فالمستدعي
# مايفرقش بين «مفيش عضوية» و«فيه عضوية بلا افتراضية» من الرد — والواجهة بتحكي الحالتين
# بنفس الرسالة. الاختبار بيثبت التطابق ده صريح بدل ما يسيب الفرق غير معروف.
NO_MEMBER_OUT=$(printf "begin;\nset local session_replication_role = replica;\ninsert into public.profiles(id,full_name,is_active) values ('eeeeeeee-0000-0000-0000-000000000001','W2 NoMembership',true) on conflict (id) do nothing;\nset local session_replication_role = origin;\nselect 'MEMBERSHIPS=' || count(*) from public.user_tenants where user_id='eeeeeeee-0000-0000-0000-000000000001';\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','eeeeeeee-0000-0000-0000-000000000001',true);\nselect 'DASH=' || public.get_dashboard_overview()::text;\nrollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T13d مفيش عضوية خالص ⇒ no_tenant زي الحالة التانية" '"error": "no_tenant"' "$NO_MEMBER_OUT"
expect_out "T13e الفرق معلن: صفر عضويات قبل النداء" 'MEMBERSHIPS=0' "$NO_MEMBER_OUT"

# T14 (مراجعة #101، البند ٩) الحساب الموقوف: is_active = false ⇒ ACCOUNT_INACTIVE،
# مش لوحة فاضية. التعديل بيترجع بعده في كل الحالات.
"${PSQL[@]}" -c "update public.profiles set is_active = false where id = '$U_ADMIN'" >/dev/null 2>&1
OUT_SUSP=$(printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','%s',true); select public.get_dashboard_overview()::text; rollback;" "$U_ADMIN" | "${PSQL[@]}" -f - 2>&1)
"${PSQL[@]}" -c "update public.profiles set is_active = true where id = '$U_ADMIN'" >/dev/null 2>&1
expect_out "T14 حساب موقوف ⇒ ACCOUNT_INACTIVE" 'ACCOUNT_INACTIVE' "$OUT_SUSP"
OUT_BACK=$(payload "$U_ADMIN")
expect_eq "T14b الحساب رجع نشط ⇒ اللوحة رجعت" "$TA" "$(printf '%s' "$OUT_BACK" | grep -o '"tenant": {[^}]*}' | grep -o '[0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}' | head -1)"

# ---------------------------------------------------------------------------
# (مراجعة الشريك على #101) البنود ٢ و٤ و٧ على رد الخادم نفسه.
# ---------------------------------------------------------------------------

# T20 (البند ٢) بنود الشهر اللي فواتيرها **لسه مش معتمدة**: مش «مفيش بنود» ومش صفر.
# بيانات التجهيز فيها فاتورة معلقة ببند ⇒ margin_rows = 0 وmonth_items_unapproved = 1،
# والحالة الصريحة `pending_approval` — وهي الحالة اللي العرض كان بيحكيها «مفيش بنود».
OUT_PENDINGSTATE=$(probe "")
expect_eq "T20 بنود غير معتمدة ⇒ الحالة pending_approval" '"margin_state": "pending_approval"' "$(printf '%s' "$OUT_PENDINGSTATE" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T20b عدّاد البنود غير المعتمدة في الرد = ١" '"month_items_unapproved": 1' "$(printf '%s' "$OUT_PENDINGSTATE" | grep -o '\"month_items_unapproved\": [0-9]*')"
expect_eq "T20c الكود بيفرّق الحالة عن الشهر الفاضي" '"code": "DASHBOARD_MARGIN_PENDING_APPROVAL"' "$(printf '%s' "$OUT_PENDINGSTATE" | grep -o '\"code\": \"[A-Z_]*\"')"

# T21 (البند ٤) إيراد صفري: النسبة مش محسوبة، مش ٠٪. بند معتمد سعره صفر ⇒ إيراد بنود = ٠.
OUT_ZERO=$(probe "$(mk_invoice '33333333-0000-0000-0000-0000000000f1' 'W2-D1-ZR' '99999999-0000-0000-0000-000000000001' 0 'now()')")
expect_eq "T21 إيراد صفري ⇒ الحالة zero_revenue" '"margin_state": "zero_revenue"' "$(printf '%s' "$OUT_ZERO" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T21b النسبة محجوبة (مش ٠٪)" '"gross_margin_pct": null' "$(printf '%s' "$OUT_ZERO" | grep -o '\"gross_margin_pct\": [^,}]*')"
expect_eq "T21c الحقل المتخطّي هو النسبة بس" '"partial_fields": ["gross_margin_pct"]' "$(printf '%s' "$OUT_ZERO" | grep -o '\"partial_fields\": \[[^]]*\]')"
expect_eq "T21d الكود بيفرّقها عن الحجب وعن الشهر الفاضي" '"code": "DASHBOARD_MARGIN_ZERO_REVENUE"' "$(printf '%s' "$OUT_ZERO" | grep -o '\"code\": \"[A-Z_]*\"')"

# T22 (البند ٤) عدّاد التكلفة المجهولة **ما بيتصفّرش** لما الهامش يتحجب: القيمة محجوبة
# والعدّاد بيفضل بيقيس الواقع. قبل التصحيح كان بيرجع صفر مع الحجب.
# الصف المشتبه نفسه تكلفته مجهولة (منتجه من شركة تانية ⇒ LEFT JOIN بيرجّع NULL)،
# فالصفين الاتنين بيتعدّوا. المهم إن العدّاد **بيقيس** بدل ما يتصفّر مع الحجب.
expect_eq "T22 عدّاد التكلفة المجهولة بيفضل صح في حالة الحجب" '"unknown_cost_rows": 2' "$(printf '%s' "$OUT_B" | grep -o '\"unknown_cost_rows\": [0-9]*')"
expect_eq "T22b القيمة نفسها محجوبة في نفس الرد" '"gross_margin_value": null' "$(printf '%s' "$OUT_B" | grep -o '\"gross_margin_value\": [^,}]*')"

# T23 (البند ٢) الحالة السليمة: مفيش سبب ولا حقل متخطّي ولا كود — والعلامة بتظهر
# في الحالات اللي ليها سبب بس.
# الحالة السليمة = بند معتمد وتكلفته **معروفة** (الصنف ...0003): مفيش تقدير ولا حجب.
# (OUT_C تكلفته مجهولة فحالته `estimated` — والحالتين مختلفتين بالقصد.)
# «كامل» = بنود معتمدة بس وتكلفتها معروفة. فاتورة التجهيز المعلقة بتتشال، وإلا الشهر
# مختلط (وهي حالة T26 بالقصد).
OUT_COMPLETE=$(probe "delete from public.invoice_items where tenant_id = '$TA';
delete from public.invoices where tenant_id = '$TA';
$(mk_invoice '33333333-0000-0000-0000-0000000000a9' 'W2-D1-OK' '99999999-0000-0000-0000-000000000003' 10 'now()')")
expect_eq "T23 الحالة السليمة = complete" '"margin_state": "complete"' "$(printf '%s' "$OUT_COMPLETE" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T23b مفيش كود في الحالة السليمة" 'no-code' "$(printf '%s' "$OUT_COMPLETE" | grep -q '\"code\": \"[A-Z_]*\"' && echo has-code || echo no-code)"
expect_eq "T23c مفيش حقول متخطّية في الحالة السليمة" '"partial_fields": []' "$(printf '%s' "$OUT_COMPLETE" | grep -o '\"partial_fields\": \[[^]]*\]')"

# T24 (البند ١) مالك الدالة **داخل** بصمة المخطط: آخر خانة في سطر `fn` هي المالك،
# ومطابقة للمالك الفعلي. الفحص ده هو اللي بيمنع رجوع العمود للغياب بصمت.
# ملاحظة: `regprocedure` بيسيب اسم المخطط برّه لما يكون في search_path، فالمطابقة على
# اسم الدالة مش على `public.` — وإلا الفحص بيدوّر على سطر مش موجود ويقارن فاضي بفاضي.
FN_OWNER=$(psql "$DB" -X -At -f scripts/w2-schema-fingerprint.sql 2>/dev/null | grep -m1 '^fn|[^|]*get_dashboard_overview()|' | awk -F'|' '{print $NF}')
REAL_OWNER=$(psql "$DB" -X -At -c "select pg_get_userbyid(proowner) from pg_proc where oid = 'public.get_dashboard_overview()'::regprocedure" 2>/dev/null)
expect_eq "T24 بصمة المخطط شايلة مالك الدالة" "$REAL_OWNER" "$FN_OWNER"

# T25 (البند ٧) دالة إصلاح العضوية: anon ممنوع، والمنح للمسجّلين بس.
expect_eq "T25 anon ممنوع من دالة الإصلاح" 'f' "$(psql "$DB" -X -At -c "select has_function_privilege('anon','public.ensure_default_tenant(boolean)','EXECUTE')" 2>/dev/null)"

# T18 (البند ٧) مسار الإصلاح: عضوية بلا افتراضية (بتخطي المشغّل، زي استرجاع نسخة)
# ⇒ دالة الإصلاح بترجّع `repaired`، والصف بيتصلّح، واللوحة بترجع بنفس المعاملة.
REPAIR_OUT=$(printf "begin;
set local session_replication_role = replica;
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values ('ffffffff-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','w2-repair@w2.test',now(),now(),now()) on conflict (id) do nothing;
insert into public.profiles(id,full_name,is_active) values ('ffffffff-0000-0000-0000-000000000001','W2 Repair',true) on conflict (id) do nothing;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values ('ffffffff-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',false);
set local session_replication_role = origin;
select 'BEFORE=' || count(*) from public.user_tenants where user_id='ffffffff-0000-0000-0000-000000000001' and is_default is not true;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000001',true);
select 'REPAIR=' || public.ensure_default_tenant()::text;
reset role;
select 'AFTER=' || count(*) from public.user_tenants where user_id='ffffffff-0000-0000-0000-000000000001' and is_default is true;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000001',true);
select 'DASH=' || public.get_dashboard_overview()::text;
rollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T18 العضوية كانت بلا افتراضية فعلًا (نفس المعاملة)" 'BEFORE=1' "$REPAIR_OUT"
expect_out "T18b الإصلاح رجّع repaired" '"status": "repaired"' "$REPAIR_OUT"
expect_out "T18c الصف بقى افتراضي" 'AFTER=1' "$REPAIR_OUT"
expect_out "T18d اللوحة رجعت بعد الإصلاح (مش no_tenant)" '"tenant": \{"id": "11111111' "$REPAIR_OUT"

# T26 (مراجعة الشريك، البند ٣) شهر فيه معتمد **وغير معتمد** مع بعض: الهامش بيتحسب من
# المعتمد، والحالة `partial_approval` مش `complete` — البنود غير المعتمدة مابتتشالش بصمت.
OUT_MIXED=$(probe "$CLEAN")
expect_eq "T26 شهر مختلط ⇒ partial_approval" '"margin_state": "partial_approval"' "$(printf '%s' "$OUT_MIXED" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T26b الكود بيعلن البنود اللي مش داخلة الحساب" '"code": "DASHBOARD_MARGIN_PARTIAL_APPROVAL"' "$(printf '%s' "$OUT_MIXED" | grep -o '\"code\": \"[A-Z_]*\"')"

# T29 (مراجعة الشريك، البند ٤) الفاتورة الملغية **مش غير معتمدة**: بندها بيتعدّ في
# محوره (cancelled) ومابيزودش عدّاد «غير معتمدة» — اللي فيه فاتورة التجهيز المعلقة بس.
CANCELLED_SQL="$(mk_invoice '33333333-0000-0000-0000-0000000000b1' 'W2-D1-CAN' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)
update public.invoices set status='cancelled', approval_status='cancelled' where id='33333333-0000-0000-0000-0000000000b1';"
OUT_CANC=$(probe "$CANCELLED_SQL")
expect_eq "T29 الملغية مش محسوبة «غير معتمدة»" '"month_items_unapproved": 1' "$(printf '%s' "$OUT_CANC" | grep -o '\"month_items_unapproved\": [0-9]*')"
expect_eq "T29b الملغية ليها محورها" '"month_items_cancelled": 1' "$(printf '%s' "$OUT_CANC" | grep -o '\"month_items_cancelled\": [0-9]*')"

# T30 (مراجعة الشريك، البند ٤) الحالتين مع بعض: إيراد صفري **و** موافقة جزئية.
# الحالة الأساسية بتفضل zero_revenue، وتغطية الاعتماد بتتقال على محورها (partial).
ZERO_MIX="delete from public.invoice_items where tenant_id = '$TA';
delete from public.invoices where tenant_id = '$TA';
$(mk_invoice '33333333-0000-0000-0000-0000000000b2' 'W2-D1-ZM' '99999999-0000-0000-0000-000000000001' 0 'now()')
$(mk_invoice '33333333-0000-0000-0000-0000000000b3' 'W2-D1-ZP' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)"
OUT_ZM=$(probe "$ZERO_MIX")
expect_eq "T30 إيراد صفري + جزئي ⇒ الحالة الأساسية zero_revenue" '"margin_state": "zero_revenue"' "$(printf '%s' "$OUT_ZM" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T30b تغطية الاعتماد بتتقال على محورها" '"approval_state": "partial"' "$(printf '%s' "$OUT_ZM" | grep -o '\"approval_state\": \"[a-z_]*\"')"

# T31 (قرار المراجع) البنود اللي `ii.tenant_id` بتاعتها شركة تانية على فاتورة شركة الشركة:
# بتستبعد من الحساب (السلوك زي ما هو)، والاستبعاد **معلن** في `cross_tenant_rows`.
# ترتيب الإدخال: الفاتورة والبنود الأول، وبعدين الاعتماد — لأن تعديل بند بعد الاعتماد
# بيرجّع الاعتماد (`trg_reset_approval_on_edit`)، فالبند الإضافي لازم ييجي قبله.
XT_SQL="$(mk_invoice '33333333-0000-0000-0000-0000000000d8' 'W2-D1-XT' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000d8','99999999-0000-0000-0000-000000000003',1,10,10,'$TB');
update public.invoices set approval_status='approved', status='approved' where id='33333333-0000-0000-0000-0000000000d8';"
OUT_XT=$(probe "$XT_SQL")
expect_eq "T31 البند المستبعد بفلتر الشركة معلن" '"cross_tenant_rows": 1' "$(printf '%s' "$OUT_XT" | grep -o '\"cross_tenant_rows\": [0-9]*')"
# الهامش = هامش الفاتورة السليمة بس (١٠ − ٤ = ٦)، والبند المستبعد مابيساهمش.
expect_eq "T31b الاستبعاد ما بيغيّرش الهامش" '"gross_margin_value": 6.00' "$(printf '%s' "$OUT_XT" | grep -o '\"gross_margin_value\": [^,}]*')"

# T32 (مراجعة الشريك، البند ٦) شهر كل بنوده على فواتير ملغية: فيه بنود، فمش «مفيش بنود».
OUT_CONLY=$(probe "delete from public.invoice_items where tenant_id = '$TA';
delete from public.invoices where tenant_id = '$TA';
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('33333333-0000-0000-0000-0000000000d9','W2-D1-CAN','cancelled','cancelled','$TA',10,10,'88888888-0000-0000-0000-000000000001',now());
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000d9','99999999-0000-0000-0000-000000000003',1,10,10,'$TA');")
expect_eq "T32 شهر كله ملغي ⇒ cancelled_only مش no_rows" '"margin_state": "cancelled_only"' "$(printf '%s' "$OUT_CONLY" | grep -o '\"margin_state\": \"[a-z_]*\"')"
expect_eq "T32b الكود بيفرّقه عن الشهر الفاضي" '"code": "DASHBOARD_MARGIN_CANCELLED_ONLY"' "$(printf '%s' "$OUT_CONLY" | grep -o '\"code\": \"[A-Z_]*\"')"

# T33 (مراجعة الشريك، البند ٥) فرع التشخيص (`_dry_run = true`) **ما بيكتبش**:
# عضوية بلا افتراضية ⇒ `would_repair`، وبعد النداء الصف لسه بلا افتراضية.
DRY_OUT=$(printf "begin;
set local session_replication_role = replica;
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values ('ffffffff-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','w2-dry@w2.test',now(),now(),now()) on conflict (id) do nothing;
insert into public.profiles(id,full_name,is_active) values ('ffffffff-0000-0000-0000-000000000005','W2 Dry',true) on conflict (id) do nothing;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values ('ffffffff-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111','admin',false);
set local session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000005',true);
select 'DRY=' || public.ensure_default_tenant(true)::text;
reset role;
select 'DEFAULTS=' || count(*) from public.user_tenants where user_id='ffffffff-0000-0000-0000-000000000005' and is_default is true;
rollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T33 التشخيص بيرجّع would_repair" '"status": "would_repair"' "$DRY_OUT"
expect_out "T33b التشخيص ما بيكتبش صف" 'DEFAULTS=0' "$DRY_OUT"

# T27 (مراجعة الشريك، البند ٧) التعدد **يفشل مقفولًا**: بنشيل الفهرس الفريد جوه المعاملة
# (وبيرجع بالـrollback)، فنقدر نكوّن الحالة اللي ممكن تحصل باسترجاع نسخة قديمة.
TWO_OUT=$(printf "begin;
set local session_replication_role = replica;
drop index public.ux_user_tenants_one_per_user;
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values ('ffffffff-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','w2-ambig@w2.test',now(),now(),now()) on conflict (id) do nothing;
insert into public.profiles(id,full_name,is_active) values ('ffffffff-0000-0000-0000-000000000003','W2 Ambiguous',true) on conflict (id) do nothing;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('ffffffff-0000-0000-0000-000000000003','11111111-1111-1111-1111-111111111111','admin',false),
 ('ffffffff-0000-0000-0000-000000000003','22222222-2222-2222-2222-222222222222','admin',false);
set local session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000003',true);
select 'REPAIR=' || public.ensure_default_tenant()::text;
reset role;
select 'DEFAULTS=' || count(*) from public.user_tenants where user_id='ffffffff-0000-0000-0000-000000000003' and is_default is true;
rollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T27 تعدد العضويات ⇒ ambiguous" '"status": "ambiguous"' "$TWO_OUT"
expect_out "T27b التعدد مابيخلّيش أي صف افتراضي (فشل مقفول)" 'DEFAULTS=0' "$TWO_OUT"

# T28 (مراجعة الشريك) عضوية نشطة بلا ملف شخصي: `no_profile` مش `inactive`.
# (الحساب ده مش موقوف، فممنوع المستخدم يقرا «الحساب موقوف».)
NOPROF_OUT=$(printf "begin;
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values ('ffffffff-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','w2-noprofile@w2.test',now(),now(),now()) on conflict (id) do nothing;
set local session_replication_role = replica;
delete from public.profiles where id = 'ffffffff-0000-0000-0000-000000000004';
insert into public.user_tenants(user_id,tenant_id,role,is_default) values ('ffffffff-0000-0000-0000-000000000004','11111111-1111-1111-1111-111111111111','admin',false);
set local session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000004',true);
select 'REPAIR=' || public.ensure_default_tenant()::text;
rollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T28 عضوية بلا ملف شخصي ⇒ no_profile (مش inactive)" '"status": "no_profile"' "$NOPROF_OUT"

# T19 (البند ٧) مستخدم بلا أي عضوية: الإصلاح **مابيخلقش** عضوية، وبيقول الحقيقة.
NO_MEMBER_REPAIR=$(printf "begin;
set local session_replication_role = replica;
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values ('ffffffff-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','w2-repair-none@w2.test',now(),now(),now()) on conflict (id) do nothing;
insert into public.profiles(id,full_name,is_active) values ('ffffffff-0000-0000-0000-000000000002','W2 Repair None',true) on conflict (id) do nothing;
set local session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000002',true);
select 'REPAIR=' || public.ensure_default_tenant()::text;
reset role;
select 'ROWS=' || count(*) from public.user_tenants where user_id='ffffffff-0000-0000-0000-000000000002';
rollback;" | "${PSQL[@]}" -f - 2>&1)
expect_out "T19 مفيش عضوية ⇒ no_membership" '"status": "no_membership"' "$NO_MEMBER_REPAIR"
expect_out "T19b الإصلاح مابيخلقش عضوية" 'ROWS=0' "$NO_MEMBER_REPAIR"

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
  expect_out "T5 الشركة وعلامة السلامة ظاهرين لمستخدم بلا صلاحية مال (عبر بوابة المال)" 'tenant.*integrity|integrity.*tenant' "$KEYS_SALES"
fi

# T6 (مراجعة #96، المانع ٢) — إثبات سلوكي إن الغلاف بينادي الجسم الداخلي.
# الفحص النصي (regex على التعريف) بيثبت النص مش النداء؛ ده بيقيس النداء نفسه.
# وضعين: على main بلا غلاف مفيش هدف للفحص ⇒ SKIP معروف (مش PASS).
# في وضع الغلاف ⇒ PASS، والغياب أو عدم النداء ⇒ FAIL.
# النداء بيتم بأدمن: بوابة المال بترفض مستخدم بلا صلاحية مبالغ قبل الجسم،
# فالفحص كان هيفشل لسبب مالوش علاقة بالغلاف.
# T34 (مراجعة الشريك، البند ١) «بند شركة مسجّلة تانية» ≠ «بند مستأجره غير مسجّل» ≠ «بند بلا مستأجر».
# الحالة التانية مش قابلة للوجود أصلًا: فيه مفتاح خارجي على `invoice_items.tenant_id` بيرفض
# مستأجر مش مسجّل (T34d بيثبت ده بالفشل الصريح). فالعدّاد بتاعها بيفضل صفر **لأن القاعدة
# بتمنعها**، مش لأن حد افترض كده.
XT3_SQL="$(mk_invoice '33333333-0000-0000-0000-0000000000e1' 'W2-D1-XT3' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000e1','99999999-0000-0000-0000-000000000003',1,10,10,'$TB');
update public.invoices set approval_status='approved', status='approved' where id='33333333-0000-0000-0000-0000000000e1';"
OUT_XT3=$(probe "$XT3_SQL")
expect_eq "T34 بند شركة مسجّلة تانية في عدّاده" '"cross_tenant_rows": 1' "$(printf '%s' "$OUT_XT3" | grep -o '\"cross_tenant_rows\": [0-9]*')"
expect_eq "T34b بند شركة مسجّلة تانية مش في عدّاد «غير مسجّل»" '"unregistered_tenant_rows": 0' "$(printf '%s' "$OUT_XT3" | grep -o '\"unregistered_tenant_rows\": [0-9]*')"
expect_eq "T34c قدّ الإيراد المستبعد معلن بالجنيه" '"excluded_revenue": 10.00' "$(printf '%s' "$OUT_XT3" | grep -o '\"excluded_revenue\": [^,}]*')"
# T34d «مستأجر غير مسجّل» مرفوض على مستوى القاعدة: الفحص هنا بيفشل صريح لو المفتاح اتشال يوم.
XT_BAD=$("${PSQL[@]}" -c "begin; insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('33333333-0000-0000-0000-0000000000e3','W2-D1-XT5','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001',now()); insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000e3','99999999-0000-0000-0000-000000000003',1,10,10,'77777777-0000-0000-0000-0000000000ee'); rollback;" 2>&1)
expect_eq "T34d مستأجر مش مسجّل مرفوض بالمفتاح الخارجي" 'fk' "$(printf '%s' "$XT_BAD" | grep -qi 'invoice_items_tenant_id_fkey' && echo fk || echo "$(printf '%s' "$XT_BAD" | tail -1 | head -c 120)")"

# T35 (مراجعة الشريك، البند ١) «بند بلا مستأجر» كمان مش قابل للوجود: الإدخال نفسه مرفوض
# على مستوى القاعدة. فالعدّاد التالت بيفضل صفر **لأن القاعدة بتمنع الصف**، والفحص هنا
# بيثبت الرفض مش بيفترضه.
XT_FILL=$("${PSQL[@]}" -c "begin; insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('33333333-0000-0000-0000-0000000000e4','W2-D1-XT6','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001',now()); insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values ('33333333-0000-0000-0000-0000000000f7','33333333-0000-0000-0000-0000000000e4','99999999-0000-0000-0000-000000000003',1,10,10,null); rollback;" 2>&1)
expect_eq "T35 بند بلا مستأجر مرفوض على مستوى القاعدة" 'rejected' "$(printf '%s' "$XT_FILL" | grep -qi 'ERROR' && echo rejected || echo "$(printf '%s' "$XT_FILL" | tail -1 | head -c 120)")"
expect_eq "T35b العدّاد التالت صفر لأن الصف مش موجود أصلًا" '"unassigned_tenant_rows": 0' "$(printf '%s' "$OUT_XT3" | grep -o '\"unassigned_tenant_rows\": [0-9]*')"

IMPL='public._money_impl_get_dashboard_overview()'
def_md5() { "${PSQL[@]}" -c "select coalesce(md5(pg_get_functiondef(to_regprocedure('$1'))),'NULL')"; }
acl_snapshot() { "${PSQL[@]}" -c "select coalesce(string_agg(x, '|' order by x),'NULL') from (select p.oid::regprocedure::text || ':' || coalesce(array_to_string(p.proacl, ','), 'NULL') as x from pg_proc p where p.oid in (to_regprocedure('$PUB'), to_regprocedure('$IMPL'))) s"; }
if [ "$GATE" = "0" ]; then
  echo "SKIP  T6 (وضع بلا غلاف) الدالة العامة مش غلاف على القاعدة دي — الفحص السلوكي مالوش هدف، ومش دليل على الغلاف"
  # T6 وT6b نقطتين في وضع الغلاف ⇒ التخطي بيعدّهم الاتنين.
  skip=$((skip+2))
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
  T6_STATE="$(printf '%s' "$PROBE_OUT" | grep -q 'W2D1_PROBE_OK' && echo probe-ok || echo probe-failed)"
  expect_eq "T6 الغلاف بينادي الجسم الداخلي (سلوكي)" 'probe-ok' "$T6_STATE"
  expect_eq "T6b التراجع رجّع المنح والتعريف" 'same' "$([ "$ACL_AFTER" = "$ACL_BEFORE" ] && [ "$IMPL_AFTER" = "$IMPL_BEFORE" ] && [ "$PUB_AFTER" = "$PUB_BEFORE" ] && echo same || echo "changed acl=$ACL_BEFORE→$ACL_AFTER impl=$IMPL_BEFORE→$IMPL_AFTER pub=$PUB_BEFORE→$PUB_AFTER")"
fi

# SKIP بيتحسب في عدّاد لوحده ومابيدخلش عدّاد النجاح أبدًا.
echo "== النتيجة: نجح $pass · فشل $fail · متخطي $skip =="
[ "$fail" -eq 0 ]
