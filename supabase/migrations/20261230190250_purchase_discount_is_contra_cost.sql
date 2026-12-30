-- 20261230190250 · خصم المشتريات المكتسب (4.2.2) حساب مقابل للتكلفة، مش إيراد
--
-- السبب: خصم المشتريات بيقلّل التكلفة. تصنيفه revenue بيخلّي ميزان المراجعة يعرضه
-- تحت الإيراد، فيطلع الإيراد أعلى من الحقيقي في العرض حتى لو القيد صح.
-- التغيير: account_type = expense · normal_balance = credit (حساب مقابل، طبيعته دائنة).
--
-- لا BEGIN/COMMIT هنا.

-- سجل الحسابات اللي أي ميجريشن زرعها: بيخلّي ملف التراجع يمسح اللي الحزمة ضافته
-- بالظبط، مش أي حساب بنفس الكود كان موجود قبلها.
create table if not exists public.migration_seeded_accounts (
  migration text not null,
  account_id uuid not null references public.chart_of_accounts(id) on delete cascade,
  primary key (migration, account_id)
);

do $guard$
declare
  _before_type text; _before_norm text; _after_type text; _after_norm text;
  _seeded int := 0; _t record; _parent uuid; _acct uuid;
begin
  perform set_config('app.writer', '20261230190250_purchase_discount_is_contra_cost', true);
  perform set_config('request.jwt.claims', '{}', true);

  select account_type::text, normal_balance::text into _before_type, _before_norm
    from public.chart_of_accounts where code = '4.2.2' order by (tenant_id is not null) desc limit 1;

  -- زرع الحساب لأي شركة مش عندها 4.2.2
  for _t in select id, name from public.tenants loop
    select id into _acct from public.chart_of_accounts where tenant_id = _t.id and code = '4.2.2' limit 1;
    if _acct is null then
      select id into _parent from public.chart_of_accounts where tenant_id = _t.id and code = '4000' limit 1;
      insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, parent_id, is_active)
      values (_t.id, '4.2.2', 'خصم المشتريات المكتسب', 'expense', 'credit', _parent, true)
      returning id into _acct;
      insert into public.migration_seeded_accounts (migration, account_id)
      values ('20261230190250_purchase_discount_is_contra_cost', _acct)
      on conflict do nothing;
      _seeded := _seeded + 1;
      raise notice 'SEEDED 4.2.2 للشركة %', _t.name;
    end if;
  end loop;

  update public.chart_of_accounts
     set account_type = 'expense', normal_balance = 'credit'
   where code = '4.2.2';

  select account_type::text, normal_balance::text into _after_type, _after_norm
    from public.chart_of_accounts where code = '4.2.2' limit 1;

  raise notice 'S1 — التصنيف قبل: % / % · بعد: % / % [%]',
    _before_type, _before_norm, _after_type, _after_norm,
    case when _after_type = 'expense' and _after_norm = 'credit' then 'PASS' else 'FAIL' end;
  if not (_after_type = 'expense' and _after_norm = 'credit') then
    raise exception 'ACCEPTANCE_FAILED: S1 — تصنيف 4.2.2 ماتغيّرش';
  end if;

  raise notice 'S2 — شركات اتزرع لها 4.2.2: % [PASS]', _seeded;
end
$guard$;
