-- test_money_impl_functions.sql
-- قبل الحزمة: select public._money_impl_get_customer_stats();
--   ⇒ ERROR: function public._money_impl_get_customer_stats() does not exist
-- بعد الحزمة: نداء التمانية تحت جلسة مستخدم حقيقي (claims sub لعضو في user_tenants)،
-- من غير SET ROLE لأن الـwrappers على المنشورة SECURITY DEFINER وبتنادي التنفيذات دي كـowner.
-- المقيس: ١ نجح · ٣ نجح · ٤ نجح · ٦ نجح · ٧ نجح.
-- ٥ فشل: column poi.purchase_order_id does not exist — والعمود مش موجود على المنشورة كمان.
-- ٨ فشل: enum document_status مفيهوش 'مكتمل' — ولا على المنشورة.
-- ٢ رجّع NOT_FOUND لما العميل مش موجود في المستأجر.
begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims','{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; s uuid; c uuid; r jsonb; b numeric;
begin
  select id into s from public.suppliers where tenant_id=t limit 1;
  if s is null then insert into public.suppliers(tenant_id,name) values (t,'مورد قياس') returning id into s; end if;
  select id into c from public.customers where tenant_id=t limit 1;
  begin b := public._money_impl_get_customer_balance_at(c); raise notice '2 get_customer_balance_at: نجح (رصيد %)', b; exception when others then raise notice '2 get_customer_balance_at: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_aging(s); raise notice '4 supplier_aging: نجح'; exception when others then raise notice '4 supplier_aging: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_chart_data(s); raise notice '5 supplier_chart_data: نجح'; exception when others then raise notice '5 supplier_chart_data: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_financial_summary(s); raise notice '6 supplier_financial_summary: نجح'; exception when others then raise notice '6 supplier_financial_summary: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_health_score(s); raise notice '7 supplier_health_score: نجح'; exception when others then raise notice '7 supplier_health_score: %', SQLERRM; end;
  begin r := public._money_impl_get_supplier_statement(s); raise notice '8 supplier_statement: نجح'; exception when others then raise notice '8 supplier_statement: %', SQLERRM; end;
end $$;
rollback;
