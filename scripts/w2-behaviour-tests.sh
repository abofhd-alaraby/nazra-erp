#!/usr/bin/env bash
# ============================================================================
# W2 · اختبارات سلوك الموجة ٢ — تحكم موجب إجباري
# كل اختبار بيتأكد إن الحالة المكسورة بقت مرفوضة، وإن الحالة السليمة لسه شغالة.
# الاستخدام: DB="postgres://..." scripts/w2-behaviour-tests.sh
# يفترض وجود بيانات الاختبار من scripts/w2-fixture.sql (شركتين + أدمن + سيلز).
# ============================================================================
set -uo pipefail
DB="${DB:-postgres://postgres@/nazra?host=/tmp/pg/lab}"
PSQL=(psql "$DB" -X -q -tA -v ON_ERROR_STOP=1)
TA=11111111-1111-1111-1111-111111111111; TB=22222222-2222-2222-2222-222222222222
U_ADMIN=aaaaaaaa-0000-0000-0000-000000000001
U_ADMIN_B=bbbbbbbb-0000-0000-0000-000000000001
U_SALES=aaaaaaaa-0000-0000-0000-000000000002
II_A=44444444-0000-0000-0000-000000000001
II_B=44444444-0000-0000-0000-000000000002
pass=0; fail=0
as_user() { printf "begin; set local role authenticated; select set_config('request.jwt.claim.sub','%s',true); %s rollback;" "$1" "$2"; }
expect() { # name expected_regex sql
  local name="$1" want="$2" sql="$3" out
  out=$(printf '%s\n' "$sql" | "${PSQL[@]}" -f - 2>&1)
  if echo "$out" | grep -qE "$want"; then
    printf 'PASS  %-58s %s\n' "$name" "$(echo "$out" | grep -oE "$want" | head -1)"; pass=$((pass+1))
  else
    printf 'FAIL  %-58s got: %s\n' "$name" "$(echo "$out" | tr '\n' ' ' | cut -c1-120)"; fail=$((fail+1))
  fi
}
echo "== الموجة ٢: اختبارات سلوك =="
expect "T1  سيلز ما يقراش مصفوفة صلاحيات زميل"        'W2_FORBIDDEN|PERMISSION_SCOPE_DENIED|PERMISSION_DENIED' "$(as_user $U_SALES "select count(*) from public.user_permission_matrix('$U_ADMIN');")"
expect "T2  سيلز يقرا مصفوفة صلاحياته هو (موجب)"      '^[1-9][0-9]*$' "$(as_user $U_SALES "select count(*) from public.user_permission_matrix('$U_SALES');")"
expect "T3  أدمن يقرا مصفوفة صلاحيات سيلز (موجب)"     '^[1-9][0-9]*$' "$(as_user $U_ADMIN "select count(*) from public.user_permission_matrix('$U_SALES');")"
expect "T4  سيلز يمسح بند فاتورة (لازم صفر صفوف)"     '^0$|permission denied' "$(as_user $U_SALES "with d as (delete from public.invoice_items where id='$II_A' returning 1) select count(*) from d;")"
expect "T5  سيلز يمسح بند شركة تانية (لازم صفر)"      '^0$|permission denied' "$(as_user $U_SALES "with d as (delete from public.invoice_items where id='$II_B' returning 1) select count(*) from d;")"
expect "T6  سيلز يعدّل فترة محاسبية (لازم صفر)"       '^0$|permission denied' "$(as_user $U_SALES "with u as (update public.fiscal_periods set is_closed=true where tenant_id='$TA' returning 1) select count(*) from u;")"
expect "T7  أدمن يعدّل فترة شركته (موجب)"             '^[1-9][0-9]*$' "$(as_user $U_ADMIN "with u as (update public.fiscal_periods set is_closed=false where tenant_id='$TA' returning 1) select count(*) from u;")"
expect "T8  أدمن شركة يعدّل حدود المنصة (لازم صفر)"   '^0$|permission denied' "$(as_user $U_ADMIN "with u as (update public.rate_limit_config set max_requests=999999 where endpoint='w2-test' returning 1) select count(*) from u;")"
expect "T9  سيلز يستهلك حد مستخدم تاني (لازم رفض)"    'W2_FORBIDDEN' "$(as_user $U_SALES "select public.check_rate_limit('$U_ADMIN','w2-test');")"
expect "T10 سيلز يستهلك حدّه هو (موجب)"               '^[tf]$'        "$(as_user $U_SALES "select public.check_rate_limit('$U_SALES','w2-test');")"
expect "T11 مستخدم بينادي مسح سجل التدقيق (لازم رفض)" 'W2_PLATFORM_ONLY|permission denied' "$(as_user $U_ADMIN "select public.purge_old_audit_records();")"
expect "T12 مستخدم بينادي assign_new_user_role (لازم رفض)" 'permission denied' "$(as_user $U_SALES "select public.assign_new_user_role('$U_SALES','$TB',true);")"
expect "T13 سيلز يقرا بنود فاتورة شركته (موجب)"       '^1$'          "$(as_user $U_SALES "select count(*) from public.invoice_items where id='$II_A';")"
expect "T14 سيلز يقرا بنود شركة تانية (لازم صفر)"     '^0$'          "$(as_user $U_SALES "select count(*) from public.invoice_items where id='$II_B';")"
expect "T15 دوال العميل الأساسية لسه متاحة (موجب)"    '^6/6$'        "select count(*)::text||'/6' from unnest(array['get_current_tenant','has_role','check_section_permission','check_permission_item','post_document_atomic','save_invoice_with_items']) nm where exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=nm and has_function_privilege('authenticated',p.oid,'EXECUTE'));"
expect "T16 الدوال المسحوبة لسه شغالة للخدمة (موجب)"  '^13/13$'      "select count(*)::text||'/13' from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(array['assign_new_user_role','purge_old_activity_logs','purge_orphan_activity_logs','recompute_register_balance','ensure_credit_note_posting_accounts','log_slow_query','nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription','save_user_limits','save_user_permission_changes','create_invite']) and has_function_privilege('service_role',p.oid,'EXECUTE');"
expect "T17 مسح سجل التدقيق شغال لدور الصيانة (موجب)" '^$' "select public.purge_old_audit_records();"
expect "T18 أدمن الشركة بيقرا حدود المعدّل (موجب)" '^[1-9][0-9]*$' "$(as_user $U_ADMIN "select count(*) from public.rate_limit_config;")"
expect "T19 سيلز يستجوب صلاحيات عضو شركة تانية (لازم رفض)" 'PERMISSION_SCOPE_DENIED|PERMISSION_DENIED' "$(as_user $U_SALES "select public.effective_permission_item('bbbbbbbb-0000-0000-0000-000000000001','invoices.delete_line');")"
expect "T20 سيلز يستجوب صلاحيات نفسه (موجب)" '^[tf]$' "$(as_user $U_SALES "select public.effective_permission_item('$U_SALES','invoices.delete_line');")"

# T21 (مراجعة #93، اعتراض ٢): سجل الحالة والتدقيق لسه بيتكتبوا بعد الحزم — والكائن في المخطط الخاص
expect "T21 سجل الحالة والتدقيق بيستمرا بعد الحزم (موجب)" '^ok [1-9][0-9]* [1-9][0-9]*$' "\
begin; \
create temp table _sl as select count(*) c from private.state_log; \
create temp table _at as select count(*) c from public.audit_trail; \
update public.invoices set subtotal = coalesce(subtotal,0) + 1 where id = (select id from public.invoices where status in ('draft','pending') order by id limit 1); \
select 'ok '||((select count(*) from private.state_log)-(select c from _sl))||' '||((select count(*) from public.audit_trail)-(select c from _at)); \
rollback;"


# T22 (مراجعة #93، الجزء ١/٣): المسار المصرّح به لسه بياخد العدّ — مش بس الممنوع بقى ممنوع
expect "T22 أدمن بياخد عدّ أصحاب الصلاحيات الحساسة (موجب)" '^[0-9]+$' "$(as_user $U_ADMIN "select public.count_users_with_sensitive_access();")"
expect "T23 سيلز ما ياخدش عدّ أصحاب الصلاحيات (لازم رفض)" 'PERMISSION_SCOPE_DENIED|PERMISSION_DENIED' "$(as_user $U_SALES "select public.count_users_with_sensitive_access();")"

# T24 (مراجعة #93، الجزء ١/٥): التدقيق بيتكتب بهوية المستخدم الفعلية مش هوية الاتصال
expect "T24 سجل الحالة بيسجّل هوية المستخدم الفعلية (موجب)" "^ok $U_ADMIN$" "\
begin; \
set local role authenticated; \
select set_config('request.jwt.claim.sub','$U_ADMIN',true); \
update public.invoices set subtotal = coalesce(subtotal,0) + 1 where id = (select id from public.invoices where status in ('draft','pending') order by id limit 1); \
reset role; \
select 'ok '||coalesce((select auth_uid::text from private.state_log order by at desc limit 1),'none'); \
rollback;"


# T25 (مراجعة #93، الجزء ٢/١): has_role بقت محروسة — عضوية الغير مرفوضة، والنفس والأدمن شغالين
# (مراجعة #93، اعتراض ١) الرفض بقى **قرار** (`f`) مش استثناء: استثناء جوّه شرط
# سياسة بيوقف الجملة كلها. الاختبار بقى يقيس القرار نفسه.
expect "T25 سيلز ما يسألش عن عضوية غيره (قرار f بلا استثناء)" '^f$' "$(as_user $U_SALES "select public.has_role('$U_ADMIN','admin');")" 
expect "T26 سيلز يسأل عن عضويته هو (موجب)" '^[tf]$' "$(as_user $U_SALES "select public.has_role('$U_SALES','sales');")"
expect "T27 أدمن يسأل عن عضوية عضو شركته (موجب)" '^[tf]$' "$(as_user $U_ADMIN "select public.has_role('$U_SALES','sales');")"
expect "T28 سيلز ما يقراش إعداد صلاحيات دور (لازم رفض)" 'PERMISSION_SCOPE_DENIED|PERMISSION_DENIED' "$(as_user $U_SALES "select public.is_admin_equivalent_custom_role(gen_random_uuid(),'$TA');")"


# T29 (مراجعة #93، الجزء ١/٤): سجل التدقيق العام بيسجّل هوية المستخدم الفعلية (مش هوية الاتصال)
expect "T29 سجل التدقيق بيسجّل هوية المستخدم (موجب)" '^ok [1-9][0-9]*$' "$(as_user $U_ADMIN "update public.customers set phone = coalesce(phone,'') where id = (select id from public.customers limit 1); reset role; select 'ok '||count(*) from public.audit_trail a where a.user_id = '$U_ADMIN';")"

# T30–T32 (مراجعة #93، ملاحظة ١): عقد فحص القسم مثبّت لكل حالة
expect "T30 المستخدم بيسأل عن قسمه هو (موجب)" '^[tf]$' "$(as_user $U_SALES "select public.check_section_permission('$U_SALES','invoices','view');")"
expect "T31 أدمن بيسأل عن عضو شركته (موجب)" '^[tf]$' "$(as_user $U_ADMIN "select public.check_section_permission('$U_SALES','invoices','view');")"
expect "T32 سيلز بيسأل عن عضو تاني (لازم رفض)" 'PERMISSION_SCOPE_DENIED|PERMISSION_DENIED' "$(as_user $U_SALES "select public.check_section_permission('$U_ADMIN','invoices','view');")"

# T33/T34 (مراجعة #93، ملاحظة ٢): سجل غايب وعضو شركة تانية — نفس الرفض بالضبط (مفيش أوراكل وجود)
expect "T33 سجل غايب بيترفض بسبب النطاق" 'PERMISSION_SCOPE_DENIED' "$(as_user $U_SALES "select public.user_permission_matrix('99999999-9999-9999-9999-999999999999');")"
expect "T34 عضو شركة تانية بيترفض بنفس السبب" 'PERMISSION_SCOPE_DENIED' "$(as_user $U_SALES "select public.user_permission_matrix('bbbbbbbb-0000-0000-0000-000000000001');")"


# T38 (مراجعة #93، الجزء ٢/٥): سجل الحالة لسه بيتكتب بهوية المستخدم بعد ضبط المنح
expect "T38 سجل الحالة بيتكتب بعد ضبط منح المحتفظ بها (موجب)" '^ok 1$' "$(as_user $U_ADMIN "update public.invoices set subtotal = coalesce(subtotal,0) + 1 where id = (select id from public.invoices where status in ('draft','pending') order by id limit 1); reset role; select 'ok '||count(*) from private.state_log where auth_uid = '$U_ADMIN';")"

# T39/T40 (الموجة ٢، W2-07): حارس ops_check كان ميّتًا (`current_user` جوّه definer = المالك)
# فبقى على هوية المستدعي. الحالتين لازم يبانوا: السيلز يترفض، والأدمن يعدّي.
expect "T39 ops_check بترفض السيلز (42501)" 'ops_check: admin only' "$(as_user $U_SALES "select public.ops_check()::text;")"
expect "T40 ops_check بتشتغل للأدمن (موجب)" 'critical' "$(as_user $U_ADMIN "select public.ops_check()::text;")"

# T41 (مراجعة #93، البند ٣) W2-04: سياسات حذف بنود الفواتير — تلات حالات مقاسة.
# لو السياسات الخمسة اتشالت، واحدة من الحالات دي هتعدّي غلط.
# (أ) أدمن شركة في شركته: بيحذف (موجب)
expect "T41a أدمن بيحذف بند في شركته (موجب)" 'DELETED' "$(as_user $U_ADMIN "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000c1','W2-41','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001'); insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values ('44444444-0000-0000-0000-0000000000c1','33333333-0000-0000-0000-0000000000c1','99999999-0000-0000-0000-000000000001',1,10,10,'$TA'); delete from public.invoice_items where id='44444444-0000-0000-0000-0000000000c1'; select 'DELETED '||count(*) from public.invoice_items where id='44444444-0000-0000-0000-0000000000c1';")"
# (ب) عضو شركة تانية: مش بيشوف ولا بيحذف بند في شركة أ (سالب)
# البند بيتعمل بمالك القاعدة (RLS بترفض الإدخال من عضو شركة تانية — وده صح في نفسه)،
# وبعدها عضو الشركة التانية بيحاول يحذفه: لازم الصف يفضل موجود.
"${PSQL[@]}" -c "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000c2','W2-41b','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001') on conflict (id) do nothing; insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values ('44444444-0000-0000-0000-0000000000c2','33333333-0000-0000-0000-0000000000c2','99999999-0000-0000-0000-000000000001',1,10,10,'$TA') on conflict (id) do nothing" >/dev/null 2>&1
# الصف من الـfixture نفسه (بند 44444444-…0001 في شركة أ). عضو الشركة التانية بيحاول
# يحذفه: لازم الصف يفضل موجود (ROWS 1) والحذف يأثر على صفر صفوف (DELETED 0).
# الصف من الـfixture (بند 44444444-…0001 في شركة أ). عضو الشركة التانية بيحاول يحذفه:
# الحذف لازم يأثر على صفر صفوف، والصف يفضل موجود — والاتنين مقاسين من مكانين:
# عدّ الحذف من ناحية المستخدم (RETURNING)، ووجود الصف من ناحية المالك (RLS بتخفيه عن المستخدم).
expect "T41b عضو شركة تانية: الحذف بيأثر على صفر صفوف" 'DELETED 0' "$(as_user 'bbbbbbbb-0000-0000-0000-000000000001' "with d as (delete from public.invoice_items where id='44444444-0000-0000-0000-000000000001' returning 1) select 'DELETED '||count(*) from d;")"
if [ "$("${PSQL[@]}" -c "select count(*) from public.invoice_items where id='44444444-0000-0000-0000-000000000001'")" = "1" ]; then
  echo "PASS  T41c الصف لسه موجود بعد محاولة عضو الشركة التانية"; pass=$((pass+1))
else
  echo "FAIL  T41c الصف اختفى بعد محاولة عضو الشركة التانية"; fail=$((fail+1))
fi

# T42 (مراجعة #93، البند ٣) W2-06: security_grant_snapshot — مصرّح بياخد صفوف، وغير المصرّح بيترفض.
expect "T42a security_grant_snapshot للمصرّح بترجع صفوف (موجب)" '^[1-9][0-9]*$' "begin; set local role service_role; select count(*) from public.security_grant_snapshot(); rollback;"
expect "T42b security_grant_snapshot بترفض المستخدم العادي" 'permission denied|42501|does not exist' "$(as_user $U_SALES "select count(*) from public.security_grant_snapshot();")"


# T43 (مراجعة #93، اعتراض ٧): سؤال العضوية حتمي لمستخدم متعدد الشركات — الهدف في
# شركة تانية بيرجّع قرار رفض (f) مش نتيجة عشوائية من `limit 1`.
expect "T43 سؤال عضوية عبر الشركات قرار ثابت (f)" '^f$' "$(as_user $U_ADMIN "select public.has_role('$U_ADMIN_B','admin');")"
# T44 (مراجعة #93، اعتراض ٨): تفويض قراءة إعداد الدور مربوط بشركة الطلب — أدمن شركة
# أ ما يقراش إعداد دور بشركة ب.
expect "T44 إعداد دور شركة تانية مرفوض" 'PERMISSION_SCOPE_DENIED' "$(as_user $U_ADMIN "select public.is_admin_equivalent_custom_role('77777777-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222');")"


# T45-T47 (قرار محمد، ١ يناير): مسار السيلز بقى مقيس بصلاحيات فعلية.
expect "T45 سيلز بيقرا فواتير شركته (موجب)" '^READS [1-9]' "$(as_user $U_SALES "select 'READS '||count(*) from public.invoices where tenant_id='$TA';")"
expect "T46 سيلز بيعدّل فاتورة شركته (موجب: صف واحد)" '^UPDATED 1$' "$(as_user $U_SALES "update public.invoices set subtotal = coalesce(subtotal,0)+1 where id='33333333-0000-0000-0000-000000000001'; select 'UPDATED '||count(*) from public.invoices where id='33333333-0000-0000-0000-000000000001' and subtotal <> 100;")"
expect "T47 سيلز ما بيشوفش فواتير شركة تانية (٠ صف)" '^READS 0$' "$(as_user $U_SALES "select 'READS '||count(*) from public.invoices where tenant_id='$TB';")"


# T48-T49 (١ يناير ٢٠٢٧): **الدالة والسياسة لازم يدّوا نفس الجواب** — دي كانت
# أخطر ملاحظة: `_full` كانت بتورّث خط الأساس والسياسة لأ. الاختبار بيقيس الاتنين
# مع بعض على نفس المستخدم، في قسم ممنوح وقسم مش ممنوح.
expect "T48 قسم مش ممنوح: الدالة والسياسة الاتنين f" 'false/false' "$(as_user $U_SALES "select public.effective_section_permission_full(auth.uid(),'inventory','view')||'/'||public.check_section_permission(auth.uid(),'inventory','view');")"
expect "T49 قسم ممنوح: الدالة والسياسة الاتنين t" 'true/true' "$(as_user $U_SALES "select public.effective_section_permission_full(auth.uid(),'customers','view')||'/'||public.check_section_permission(auth.uid(),'customers','view');")"

echo "== النتيجة: نجح $pass · فشل $fail =="
[ "$fail" -eq 0 ]
