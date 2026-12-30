-- ---------------------------------------------------------------------------
-- حارس الانحراف: نص المنشورة مقابل اللي الحزمة اتفقت عليه.
--
-- بيتشغّل على قاعدة فيها بيانات (نسخة من المنشورة)، ومابيتخطاش: كل عنصر
-- بيطبع سطر OK أو FAILED، وأي FAILED بيوقف السكربت بخطأ.
--
-- مفيش أي كتابة هنا. قراءة كتالوج فقط.
-- ---------------------------------------------------------------------------
\set ON_ERROR_STOP on

\echo 'PUBLISHED-DRIFT: بداية الفحص'

do $drift$
declare
  v_fail integer := 0;
  v_md5 text;
  v_name text;
  v_expected text[];
  v_pair record;
begin
  for v_pair in
    select * from (values
      ('handle_new_user', 'public.handle_new_user()'::regprocedure::text,
       array['672dc9c51f15e54770de0a4b42e91b7e','8f3ce1db88da13ad3cec09116968cf03']),
      ('set_tenant_id_default', 'public.set_tenant_id_default()'::regprocedure::text,
       array['b4e6e3919b604fe53f513c3c38639a3a','4432237b2a23b444b6d6fd898ca5bd46']),
      ('guard_tenant_write', 'public.guard_tenant_write()'::regprocedure::text,
       array['ccfee9a62b9df786064e143563861230','026379995b63fe5427af7acf25d578a0']),
      ('posting_map_health', 'public.posting_map_health(uuid)'::regprocedure::text,
       array['b09d902d340f7531f7e08eacd00cfab2','577c8e74c590ec06c4926924863c42d0']),
      ('provision_tenant_core', 'private.provision_tenant_core(uuid,text,text,text,integer)'::regprocedure::text,
       array['a9f8d93a4bfa032b294a5064161dc31c','85483898e8f32821bf386dfaf12bb787']),
      ('ensure_fiscal_periods', 'private.ensure_fiscal_periods(uuid,uuid)'::regprocedure::text,
       array['acb4338b6d7bba3a8745ed89d362a585','21a4c6642f94e60b7088bfcac3d9b02b'])
    ) as t(name, sig, expected)
  loop
    v_name := v_pair.name;
    v_expected := v_pair.expected;
    execute format('select md5(pg_get_functiondef(%L::regprocedure))', v_pair.sig) into v_md5;
    if v_md5 = any (v_expected) then
      raise notice 'PUBLISHED-DRIFT: OK % md5=%', v_name, v_md5;
    else
      raise warning 'PUBLISHED-DRIFT: FAILED % md5=% (المتوقع أحد %)', v_name, v_md5, v_expected;
      v_fail := v_fail + 1;
    end if;
  end loop;

  -- القيد كمان: بصمة المنشورة، أو النسخة الموسّعة اللي فيها PURCHASE_DISCOUNT.
  -- (مفيش بصمة مخترعة هنا: الشرط هو بصمة المنشورة المعروفة، أو نص فيه المفتاح
  --  الجديد فعلًا.)
  declare
    v_def text;
  begin
    select pg_get_constraintdef(oid) into v_def
      from pg_constraint
     where conname = 'posting_account_map_key_chk'
       and conrelid = 'public.posting_account_map'::regclass;
    v_md5 := md5(v_def);
    if v_md5 = '83b55ede42e24c5703b61567d2fdb524'
       or position('PURCHASE_DISCOUNT' in coalesce(v_def, '')) > 0 then
      raise notice 'PUBLISHED-DRIFT: OK posting_account_map_key_chk md5=%', v_md5;
    else
      raise warning 'PUBLISHED-DRIFT: FAILED posting_account_map_key_chk md5=%', v_md5;
      v_fail := v_fail + 1;
    end if;
  end;

  if v_fail > 0 then
    raise exception 'PUBLISHED-DRIFT: % عنصر مختلف عن المنشورة — الحارس وقف', v_fail;
  end if;
  raise notice 'PUBLISHED-DRIFT: خلص — كل العناصر مطابقة';
end
$drift$;
