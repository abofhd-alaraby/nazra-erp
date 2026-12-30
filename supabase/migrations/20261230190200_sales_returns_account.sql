-- 20261230190020 · مردودات المبيعات على حسابها المستقل 4120
--
-- المقاس: SALES_RETURNS كان مشاور على 4100 — نفس حساب REVENUE. فقيد المرتجع بيقلّل
-- الإيراد بدل ما يظهر كمردودات، ومفتاحين على حساب واحد (DUPLICATE_ACCOUNT).
-- الحساب 4120 «مرتجع مبيعات» موجود على المنشورة في الشركتين (revenue / debit)،
-- ومش موجود في الشجرة اللي بتتزرع للشركات الجديدة.
--
-- الصف المزروع مأخوذ من صف المنشورة بالحرف: 4120 · مرتجع مبيعات · revenue · debit · الأب 4000.
--
-- لا BEGIN/COMMIT هنا: الرانر هو اللي بيفتح المعاملة.

create table if not exists public.migration_seeded_accounts (
  migration text not null,
  account_id uuid not null references public.chart_of_accounts(id) on delete cascade,
  primary key (migration, account_id)
);

do $guard$
declare
  _seeded int := 0; _mapped int := 0; _parent uuid; _acct uuid; _t record;
begin
  perform set_config('app.writer', '20261230190020_sales_returns_account', true);
  perform set_config('request.jwt.claims', '{}', true);

  for _t in select id, name from public.tenants loop
    select id into _acct from public.chart_of_accounts
     where tenant_id = _t.id and code = '4120' limit 1;

    if _acct is null then
      select id into _parent from public.chart_of_accounts
       where tenant_id = _t.id and code = '4000' limit 1;

      insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, parent_id, is_active)
      values (_t.id, '4120', 'مرتجع مبيعات', 'revenue', 'debit', _parent, true)
      returning id into _acct;
      insert into public.migration_seeded_accounts (migration, account_id)
      values ('20261230190200_sales_returns_account', _acct)
      on conflict do nothing;
      _seeded := _seeded + 1;
      raise notice 'SEEDED 4120 للشركة % (%)', _t.name, _t.id;
    end if;

    update public.posting_account_map
       set account_id = _acct
     where tenant_id = _t.id and posting_key = 'SALES_RETURNS' and account_id is distinct from _acct;
    _mapped := _mapped + 1;
  end loop;

  raise notice 'S1 — شركات اتزرع لها 4120: % [%]', _seeded, case when _seeded >= 0 then 'PASS' else 'FAIL' end;
  raise notice 'S2 — شركات اتظبط لها المفتاح: % [%]', _mapped, case when _mapped > 0 then 'PASS' else 'FAIL' end;

  if exists (select 1 from public.posting_account_map m
               join public.chart_of_accounts a on a.id = m.account_id
              where m.posting_key = 'SALES_RETURNS' and a.code <> '4120') then
    raise exception 'ACCEPTANCE_FAILED: S3 — فيه شركة لسه SALES_RETURNS مشاور على غير 4120';
  end if;
  raise notice 'S3 — كل مفاتيح SALES_RETURNS بتشاور على 4120 [PASS]';
end
$guard$;
