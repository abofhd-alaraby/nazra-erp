-- 20261230190800 · موقع 4.2.2 في شجرة الحسابات
--
-- القياس: الحساب `4.2.2` «خصم المشتريات المكتسب» نوعه expense/credit،
-- و`parent_id` فاضي عند الشركتين — يعني في شجرة الحسابات بيطلع جذر يتيم
-- بره أي مجموعة، مش تحت التكلفة اللي هو تعديل عليها.
-- الكود `4.2.2` أصله من عائلة 4000 (الإيراد) — تصنيف تاريخي؛ التصنيف المحاسبي
-- الصح هو expense/credit، وده اللي الحزمة ضبطته. الكود مش بيتغيّر هنا:
-- تغييره بيلمس مراجع الشريك، وده قرار منفصل.
--
-- الموقع: تحت `5000` (تكلفة المبيعات) زي `5100` — عشان يظهر في الشجرة مع
-- التكلفة اللي بيعدّلها، مش مع الإيراد اللي مش منه.
--
-- لا BEGIN/COMMIT هنا.

do $guard$
declare _fixed int := 0; _t record; _parent uuid; _acct uuid;
begin
  perform set_config('app.writer', '20261230190800_purchase_discount_parent', true);
  perform set_config('request.jwt.claims', '{}', true);

  for _t in select id from public.tenants loop
    select id into _parent from public.chart_of_accounts where tenant_id = _t.id and code = '5000' limit 1;
    if _parent is null then
      -- مجموعة التكلفة نفسها ناقصة عند الشركة دي: بنعملها، من غير أي رصيد،
      -- عشان 4.2.2 و5100 يبقوا تحت مجموعة واحدة.
      insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      values (_t.id, '5000', 'تكلفة المبيعات', 'expense', 'debit', true)
      returning id into _parent;
      insert into public.migration_seeded_accounts (migration, account_id)
      values ('20261230190800_purchase_discount_parent', _parent) on conflict do nothing;
    end if;
    select id into _acct from public.chart_of_accounts where tenant_id = _t.id and code = '4.2.2' limit 1;
    if _acct is null then
      select id into _acct from public.chart_of_accounts where tenant_id = _t.id and code = '4.2.2' limit 1;
    end if;
    if _parent is not null and _acct is not null then
      update public.chart_of_accounts
         set parent_id = _parent
       where id = _acct and parent_id is distinct from _parent;
      if found then _fixed := _fixed + 1; end if;
    end if;
  end loop;

  raise notice 'G8 — حسابات 4.2.2 اتظبط موقعها تحت 5000: % [%]', _fixed,
    case when exists (select 1 from public.chart_of_accounts where code = '4.2.2' and parent_id is null)
      then 'FAIL: لسه فيه حساب بدون أب' else 'PASS' end;
  if exists (select 1 from public.chart_of_accounts where code = '4.2.2' and parent_id is null) then
    raise exception 'ACCEPTANCE_FAILED: G8';
  end if;
end
$guard$;
