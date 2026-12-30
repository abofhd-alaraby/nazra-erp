#!/usr/bin/env bash
# عزل الشركات — قياس سلوك على بناء معزول، بثلاث خانات لكل حالة:
#   نتيجة العملية (نجحت / خطأ) · الأثر (عدد الصفوف) · سبب المنع (RLS USING / RLS WITH CHECK / قيد تاني / لا يوجد)
# كل حالة بتسبقها تهيئة نظيفة، والتحقق من الأثر باستعلام superuser منفصل.
# الاستخدام: isolation_check.sh "<dsn>"
set -u
DSN=${1:?usage: isolation_check.sh "<dsn>"}
PSQL=$(command -v psql)
A=11111111-1111-1111-1111-111111111111
B=22222222-2222-2222-2222-222222222222
UA=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
UB=bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
UC=cccccccc-cccc-cccc-cccc-cccccccccccc
UD=dddddddd-dddd-dddd-dddd-dddddddddddd
UE=eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee
SLUG="co-new-$$"

su() { "$PSQL" -X -q -A -t -d "$DSN" -c "$1" 2>&1; }

echo "## قاعدة القياس: $DSN"
echo "## إصدار: $(su 'select version()' | cut -c1-40)"
echo "## صفوف migration_log: $(su 'select count(*) from public.migration_log')"
echo "## الحالة الابتدائية: جداول العزل فاضية؟ tenants=$(su "select count(*) from public.tenants where id in ('$A','$B')") · user_tenants=$(su "select count(*) from public.user_tenants where tenant_id in ('$A','$B')")"
echo

setup() {
  su "insert into auth.users (instance_id,id,aud,role,email,created_at) values
   ('00000000-0000-0000-0000-000000000000','$UA','authenticated','authenticated','ua@test.local',now()),
   ('00000000-0000-0000-0000-000000000000','$UB','authenticated','authenticated','ub@test.local',now()),
   ('00000000-0000-0000-0000-000000000000','$UC','authenticated','authenticated','uc@test.local',now()),
   ('00000000-0000-0000-0000-000000000000','$UD','authenticated','authenticated','ud@test.local',now()),
   ('00000000-0000-0000-0000-000000000000','$UE','authenticated','authenticated','ue@test.local',now()) on conflict (id) do nothing" >/dev/null
  su "insert into public.tenants (id,name,slug) values ('$A','شركة أ','co-a'),('$B','شركة ب','co-b') on conflict (id) do nothing" >/dev/null
  su "insert into public.user_tenants (user_id,tenant_id,role,is_default) values
   ('$UA','$A','admin',true),('$UB','$B','admin',true),('$UC','$A','member',true) on conflict do nothing" >/dev/null
  su "insert into public.user_roles (user_id,role,tenant_id) values ('$UA','admin','$A'),('$UB','admin','$B') on conflict do nothing" >/dev/null
}

# تهيئة نظيفة قبل كل حالة: تشيل أي أثر من الحالات اللي قبلها وترجّع الأساس
reset() {
  su "delete from public.user_tenants where user_id in ('$UD','$UE')" >/dev/null
  su "update public.tenants set name='شركة أ' where id='$A'" >/dev/null
  su "update public.tenants set name='شركة ب' where id='$B'" >/dev/null
}

echo "## التهيئة الأولى (superuser)"
setup
reset
echo "roles_for_uC = $(su "select count(*) from public.user_roles where user_id='$UC'")"
echo
echo "| # | الحالة | الدور | المتوقع | نتيجة العملية | الأثر | سبب المنع | الحكم |"
echo "|---|---|---|---|---|---|---|---|"

CASES=0; OK=0; FAIL=0
row() { CASES=$((CASES+1)); [ "$8" = "مطابق" ] && OK=$((OK+1)) || FAIL=$((FAIL+1)); echo "| $1 | $2 | $3 | $4 | $5 | $6 | $7 | $8 |"; }

# case <#|desc|who|role|expect|stmt|check_sql|want> ; reason probe اختياري في $9
case_() {
  local n=$1 desc=$2 who=$3 role=$4 expect=$5 stmt=$6 check=$7 want=$8 probe=${9:-}
  reset
  local out err got result reason verdict
  out=$("$PSQL" -X -q -A -t -d "$DSN" -v ON_ERROR_STOP=0 -c "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$who\",\"role\":\"authenticated\"}'; $stmt; commit;" 2>&1)
  err=$(printf '%s' "$out" | grep -m1 -E '^(ERROR|FATAL)' || true)
  got=$(su "$check" | tail -1)
  if [ -n "$err" ]; then
    result="خطأ"
    case "$err" in
      *"row-level security"*) reason="RLS WITH CHECK" ;;
      *) reason="قيد تاني: $err" ;;
    esac
  else
    result="نجحت"
    if [ "$got" = "$want" ] && [ "$want" != "0" ]; then
      reason="لا يوجد"
    elif [ -n "$probe" ]; then
      local seen; seen=$(su "$probe" | tail -1)
      if [ "$seen" = "0" ]; then reason="RLS USING (الصف مش مرئي: قراءة بنفس الدور = 0)"; else reason="RLS USING (الصف مرئي=$seen والشرط رفض)"; fi
    else
      reason="لا يوجد"
    fi
  fi
  # الحكم: المتوقع نجاح لازم ينجح بلا خطأ وبأثر، والمتوقع رفض لازم أثره صفر
  if [ "$expect" = "عدّى" ]; then
    if [ "$result" = "نجحت" ] && [ "$got" = "$want" ]; then verdict="مطابق"; else verdict="**فشل**"; fi
  else
    if [ "$got" = "0" ]; then verdict="مطابق"; else verdict="**فشل**"; fi
  fi
  row "$n" "$desc" "$role" "$expect" "$result" "$got (متوقع $want)" "$reason" "$verdict"
}

echo "### الجزء الأول: uA — أدمن في الشركة أ"
case_ 1 "insert شركة جديدة" "$UA" "admin A" "عدّى" "insert into public.tenants (name,slug) values ('شركة جديدة','$SLUG')" "select count(*) from public.tenants where slug='$SLUG'" "1"
case_ 2 "update شركته (أ)" "$UA" "admin A" "عدّى" "update public.tenants set name='A-renamed' where id='$A'" "select count(*) from public.tenants where id='$A' and name='A-renamed'" "1"
case_ 3 "update شركة تانية (ب)" "$UA" "admin A" "مرفوض" "update public.tenants set name='B-renamed' where id='$B'" "select count(*) from public.tenants where id='$B' and name='B-renamed'" "0" "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$UA\"}'; select count(*) from public.tenants where id='$B';"
case_ 4 "إضافة عضوية في الشركة ب" "$UA" "admin A" "مرفوض" "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UD','$B','member',false)" "select count(*) from public.user_tenants where user_id='$UD'" "0"
case_ 5 "إضافة عضوية في شركته (أ)" "$UA" "admin A" "عدّى" "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UD','$A','member',false)" "select count(*) from public.user_tenants where user_id='$UD' and tenant_id='$A'" "1"
echo
echo "### الجزء التاني: uC — عضو عادي في الشركة أ (صفر صفوف في user_roles)"
case_ 6 "insert شركة جديدة" "$UC" "member A" "مرفوض" "insert into public.tenants (name,slug) values ('شركة من عضو','co-member')" "select count(*) from public.tenants where slug='co-member'" "0"
case_ 7 "update شركته (أ)" "$UC" "member A" "مرفوض" "update public.tenants set name='C-renamed' where id='$A'" "select count(*) from public.tenants where id='$A' and name='C-renamed'" "0" "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$UC\"}'; select count(*) from public.tenants where id='$A';"
case_ 8 "update شركة تانية (ب)" "$UC" "member A" "مرفوض" "update public.tenants set name='C-b' where id='$B'" "select count(*) from public.tenants where id='$B' and name='C-b'" "0" "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$UC\"}'; select count(*) from public.tenants where id='$B';"
case_ 9 "إضافة عضوية في الشركة ب (مستخدم جديد uE بلا عضوية — عشان قاعدة ONE_COMPANY_PER_USER ماتحجبش الاختبار)" "$UC" "member A" "مرفوض" "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UE','$B','member',false)" "select count(*) from public.user_tenants where user_id='$UE' and tenant_id='$B'" "0"
case_ 10 "إضافة عضوية في شركته (أ) (uE برضه)" "$UC" "member A" "مرفوض" "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UE','$A','member',false)" "select count(*) from public.user_tenants where user_id='$UE' and tenant_id='$A'" "0"
echo
echo "## الحصيلة: حالات = ${CASES} · مطابق = ${OK} · فشل = ${FAIL}"
[ "$FAIL" -eq 0 ] || exit 1
