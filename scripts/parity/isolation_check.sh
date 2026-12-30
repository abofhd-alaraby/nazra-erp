#!/usr/bin/env bash
# عزل الشركات — قياس سلوك فعلي على بناء معزول.
# الاستخدام: isolation_check.sh "<dsn>"
# كل محاولة في جلسة psql منفصلة، والتحقق من الأثر باستعلام superuser منفصل.
set -u
DSN=${1:?usage: isolation_check.sh "<dsn>"}
PSQL=$(command -v psql)
A=11111111-1111-1111-1111-111111111111
B=22222222-2222-2222-2222-222222222222
UA=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
UB=bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
UC=cccccccc-cccc-cccc-cccc-cccccccccccc
UD=dddddddd-dddd-dddd-dddd-dddddddddddd

su() { "$PSQL" -X -q -A -t -d "$DSN" -c "$1" 2>&1; }

echo "## قاعدة القياس: $DSN"
echo "## إصدار: $(su 'select version()' | cut -c1-40)"
echo "## الشجرة: $(su 'select count(*) from supabase_migrations.schema_migrations' 2>/dev/null || echo n/a) صف في schema_migrations"
echo

echo "## التهيئة (superuser)"
su "insert into auth.users (instance_id,id,aud,role,email,created_at) values
 ('00000000-0000-0000-0000-000000000000','$UA','authenticated','authenticated','ua@test.local',now()),
 ('00000000-0000-0000-0000-000000000000','$UB','authenticated','authenticated','ub@test.local',now()),
 ('00000000-0000-0000-0000-000000000000','$UC','authenticated','authenticated','uc@test.local',now()),
 ('00000000-0000-0000-0000-000000000000','$UD','authenticated','authenticated','ud@test.local',now()) on conflict (id) do nothing" | head -3
su "insert into public.tenants (id,name,slug) values ('$A','شركة أ','co-a'),('$B','شركة ب','co-b') on conflict (id) do nothing" | head -3
su "insert into public.user_tenants (user_id,tenant_id,role,is_default) values
 ('$UA','$A','admin',true),('$UB','$B','admin',true),('$UC','$A','member',true) on conflict do nothing" | head -3
su "insert into public.user_roles (user_id,role,tenant_id) values ('$UA','admin','$A'),('$UB','admin','$B') on conflict do nothing" | head -3
echo "roles_for_uC = $(su "select count(*) from public.user_roles where user_id='$UC'")"
echo

# attempt <رقم> <uuid> <دور> <المتوقع> <وصف> <SQL> <استعلام التحقق> <المتوقع في التحقق>
attempt() {
  local n=$1 who=$2 role=$3 expect=$4 desc=$5 stmt=$6 check=$7 want=$8
  local out err got
  out=$("$PSQL" -X -q -A -t -d "$DSN" -v ON_ERROR_STOP=0 -c "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$who\",\"role\":\"authenticated\"}'; $stmt; commit;" 2>&1)
  err=$(printf '%s' "$out" | grep -m1 -E '^(ERROR|FATAL)' || true)
  got=$(su "$check" | tail -1)
  echo "[$n] $desc"
  echo "    الدور: $who ($role) · المتوقع: $expect"
  echo "    الأمر: $stmt"
  if [ -n "$err" ]; then echo "    المخرج: $err"; else echo "    المخرج: (بدون خطأ)"; fi
  echo "    التحقق (superuser): $check"
  echo "    الناتج: $got · المتوقع: $want"
  if [ "$got" = "$want" ]; then echo "    الحكم: مطابق"; else echo "    الحكم: غير مطابق"; fi
  echo
}

echo "## الجزء الأول: uA — عضو أدمن في الشركة أ"
attempt 1 "$UA" "admin A" "عدّى" "insert شركة جديدة" \
  "insert into public.tenants (name,slug) values ('شركة جديدة','co-new')" \
  "select count(*) from public.tenants where slug='co-new'" "1"
attempt 2 "$UA" "admin A" "عدّى" "update شركته (أ)" \
  "update public.tenants set name='A-renamed' where id='$A'" \
  "select name from public.tenants where id='$A'" "A-renamed"
attempt 3 "$UA" "admin A" "مرفوض" "update شركة تانية (ب)" \
  "update public.tenants set name='B-renamed' where id='$B'" \
  "select name from public.tenants where id='$B'" "شركة ب"
attempt 4 "$UA" "admin A" "مرفوض" "إضافة عضوية في الشركة ب" \
  "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UD','$B','member',false)" \
  "select count(*) from public.user_tenants where user_id='$UD' and tenant_id='$B'" "0"
attempt 5 "$UA" "admin A" "عدّى" "إضافة عضوية في شركته (أ)" \
  "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UD','$A','member',false)" \
  "select count(*) from public.user_tenants where user_id='$UD' and tenant_id='$A'" "1"

echo "## الجزء التاني: uC — عضو عادي في الشركة أ (صفر صفوف في user_roles)"
attempt 6 "$UC" "member A" "مرفوض" "insert شركة جديدة" \
  "insert into public.tenants (name,slug) values ('شركة من عضو','co-member')" \
  "select count(*) from public.tenants where slug='co-member'" "0"
attempt 7 "$UC" "member A" "مرفوض" "update شركته (أ)" \
  "update public.tenants set name='C-renamed' where id='$A'" \
  "select name from public.tenants where id='$A'" "A-renamed"
attempt 8 "$UC" "member A" "مرفوض" "update شركة تانية (ب)" \
  "update public.tenants set name='C-b' where id='$B'" \
  "select name from public.tenants where id='$B'" "شركة ب"
attempt 9 "$UC" "member A" "مرفوض" "إضافة عضوية في الشركة ب" \
  "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UB','$B','member',false)" \
  "select count(*) from public.user_tenants where user_id='$UB' and tenant_id='$B' and role='member'" "0"
attempt 10 "$UC" "member A" "مرفوض" "إضافة عضوية في شركته (أ)" \
  "insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('$UB','$A','member',false)" \
  "select count(*) from public.user_tenants where user_id='$UB' and tenant_id='$A'" "0"

echo "## سبب كل رفض — RLS ولا قاعدة عمل"
probe() {
  local who=$1 label=$2 sql=$3
  local out
  out=$("$PSQL" -X -q -A -t -d "$DSN" -c "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$who\",\"role\":\"authenticated\"}'; $sql; commit;" 2>&1 | tail -1)
  echo "    $label: $out"
}
echo "  (3) uA يقرأ شركة ب — لو 0 يبقى الرفض من RLS USING (الصف مش مرئي)، مش قاعدة عمل"
probe "$UA" "uA يرى صفوف من tenants = " "select count(*) from public.tenants where id='$B'"
echo "  (7) uC يقرأ شركته أ — لو 1 يبقى الصف مرئي والرفض من USING بتاع UPDATE (has_role)"
probe "$UC" "uC يرى صفوف من tenants = " "select count(*) from public.tenants where id='$A'"
echo "  (8) uC يقرأ شركة ب"
probe "$UC" "uC يرى شركة ب = " "select count(*) from public.tenants where id='$B'"
