-- test_money_impl_supplier_fixes.sql
-- قبل: _money_impl_get_supplier_chart_data ⇒ ERROR: column poi.purchase_order_id does not exist
-- بعد: بترجّع jsonb ({"monthly_data": [], "top_products": []} على بيانات فاضية) — صفر صفوف نجاح مش فشل،
--       المهم إنها مش بترمي.
-- statement: لسه بترمي invalid input value for enum document_status — مش متصلحة في الحزمة دي،
--       والقيم العربية جوّه الدالة labels للعرض مش مقارنات. مكان المقارنة لسه مش محدد بالقياس.
begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims','{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; s uuid; r jsonb;
begin
  select id into s from public.suppliers where tenant_id=t limit 1;
  if s is null then insert into public.suppliers(tenant_id,name) values (t,'مورد') returning id into s; end if;
  begin r := public._money_impl_get_supplier_chart_data(s); raise notice 'chart_data: نجح · %', left(r::text,60); exception when others then raise notice 'chart_data: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_statement(s); raise notice 'statement: نجح · %', left(r::text,60); exception when others then raise notice 'statement: %', SQLERRM; end;
end $$;
rollback;
