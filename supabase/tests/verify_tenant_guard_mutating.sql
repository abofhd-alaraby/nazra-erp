-- =====================================================================
-- verify_tenant_guard_mutating.sql — **فحوص التعديل** لحزمة حارس الشركة.
--
-- ليه ملف منفصل (جولة ٢٠٢٦-١٢-٢٩): الفحص الأساسي `verify_tenant_guard.sql` بيتشغّل على
-- قاعدة شغالة، فمايقدرش يعدّل حمايات. الفحوص اللي هنا **بتعدّل** عشان تثبت إن الحارس
-- بيمسك فعلًا (تخفيف سياسة العزل · تبديل تعريف دالة الحارس)، وبترجّع كل حاجة في معاملة
-- اترجعت — لكن ملف بيتشغّل على المنشورة مش مكانه إنه يفكّ حماية ويرجّعها.
--
-- **البوابة:** الملف بيرفض يشتغل إلا لو:
--   · `select set_config('nz.disposable_db','1',false);` — علم صريح، أو
--   · `select set_config('nz.disposable_db_name','<اسم القاعدة>',false);` و`current_database()` مطابقه.
-- غير كده: `MUTATING_REFUSED` وبيخرج بكود ٣ من غير ما يلمس حاجة.
--
-- التنفيذ: `psql -v ON_ERROR_STOP=0 -f verify_tenant_guard_mutating.sql`
-- الحكم من سطور `RSLT` زي الملف الأساسي. العدد محسوب: `grep -c "RSLT o[k]"`.
-- =====================================================================
\set ON_ERROR_STOP on

do $$
declare
  _name text := nullif(current_setting('nz.disposable_db_name', true), '');
  _flag text := nullif(current_setting('nz.disposable_db', true), '');
begin
  if _flag = '1' then
    raise notice 'MUTATING_ALLOWED: علم nz.disposable_db=1 · db=%', current_database();
    return;
  end if;
  if _name is not null and current_database() = _name then
    raise notice 'MUTATING_ALLOWED: db=% مطابق للاسم المحدد', current_database();
    return;
  end if;
  raise exception 'MUTATING_REFUSED: الفحص ده بيعدّل حمايات على القاعدة (تخفيف سياسة + تبديل دالة). current_database()=%. حدّد nz.disposable_db=1 أو nz.disposable_db_name=<اسم القاعدة>', current_database();
end $$;

-- ١) خط أساس العزل: بعد تخفيف سياسة SELECT، `authenticated` لازم يشوف صف بلا شركة.
--    من غير ده، «شاف صفر» ممكن يكون لسبب تاني خالص مش السياسة.
begin;
do $$
declare
  _probe text := '__rls_mut_' || replace(gen_random_uuid()::text, '-', '');
  _owner int; _auth int; _p text;
begin
  begin
    insert into public.system_settings(setting_key, setting_value, category, description)
    values (_probe, '{}'::jsonb, 'probe', 'mutating baseline probe');
    select count(*) into _owner from public.system_settings where setting_key = _probe;
    if coalesce(_owner,0) < 1 then
      raise exception 'RSLT fail FAIL_BASELINE_OWNER: المالك مش شايف الصف اللي زرعه — القياس مش صالح';
    end if;
    set local role authenticated;
    select count(*) into _auth from public.system_settings where setting_key = _probe;
    reset role;
    if coalesce(_auth,0) <> 0 then
      raise exception 'RSLT fail FAIL_BASELINE_ISOLATION: authenticated شاف % صف قبل أي تخفيف', _auth;
    end if;
    for _p in select policyname from pg_policies
              where schemaname = 'public' and tablename = 'system_settings' and cmd in ('SELECT','ALL')
    loop
      execute format('alter policy %I on public.system_settings using (true)', _p);
    end loop;
    set local role authenticated;
    select count(*) into _auth from public.system_settings where setting_key = _probe;
    reset role;
    if coalesce(_auth,0) < 1 then
      raise exception 'RSLT fail FAIL_BASELINE_MUTATION: حتى بعد تخفيف السياسة authenticated شاف ٠ — الرفض مش من السياسة';
    end if;
    raise notice 'RSLT ok OK_BASELINE_AFTER_WEAKENING: بعد تخفيف السياسة authenticated شاف % صف — الرفض الأصلي من السياسة', _auth;
  exception when others then
    begin reset role; exception when others then null; end;
    if sqlerrm like 'RSLT fail%' then raise notice '%', sqlerrm;
    else raise notice 'RSLT fail FAIL_BASELINE_UNEXPECTED: % (sqlstate %)', sqlerrm, sqlstate; end if;
  end;
end $$;
rollback;

-- ٢) الكناري: تبديل تعريف دالة الحارس يثبت إن الحارس بيشتغل على `tenant_id` بس.
begin;
do $$
declare _probe text := '__canary_' || replace(gen_random_uuid()::text, '-', '');
begin
  begin
    insert into public.system_settings(setting_key, setting_value, category, description)
    values (_probe, '{}'::jsonb, 'probe', 'canary probe');
    create or replace function public.prevent_tenant_reassignment() returns trigger
      language plpgsql as $fn$ begin raise exception 'CANARY_GUARD_FIRED'; end $fn$;
    begin
      update public.system_settings set setting_value = setting_value where setting_key = _probe;
      raise notice 'RSLT ok OK_GUARD_NOT_FIRED_ON_OTHER_COLUMN: تحديث عمود تاني عدّى والحارس ما اشتغلش';
    exception when others then
      raise exception 'RSLT fail FAIL_GUARD_FIRED_ON_OTHER_COLUMN: الحارس اشتغل على تحديث مش بيلمس tenant_id (%)', sqlerrm;
    end;
    begin
      update public.system_settings set tenant_id = tenant_id where setting_key = _probe;
      raise exception 'RSLT fail FAIL_CANARY_INERT: الكناري ماشتغلش على tenant_id — التعدية اللي فوق مش دليل';
    exception when sqlstate 'P0001' then
      if sqlerrm like 'FAIL_CANARY_INERT%' then raise; end if;
      raise notice 'RSLT ok OK_CANARY: الكناري اشتغل على tenant_id (فالتعدية اللي فوق حقيقية)';
    end;
  exception when others then
    if sqlerrm like 'RSLT fail%' then raise notice '%', sqlerrm;
    else raise notice 'RSLT fail FAIL_CANARY_UNEXPECTED: % (sqlstate %)', sqlerrm, sqlstate; end if;
  end;
end $$;
rollback;
