create or replace function public.get_dashboard_overview() returns jsonb language sql stable as $$
  select public._money_impl_get_dashboard_overview() $$;
insert into public.tenants(id,name,slug) values
 ('11111111-1111-1111-1111-111111111111','A','a'),
 ('22222222-2222-2222-2222-222222222222','B','b');
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',true);
insert into public.customers(id,name,tenant_id) values ('88888888-0000-0000-0000-000000000001','c','11111111-1111-1111-1111-111111111111');
insert into public.products(id,name,tenant_id,cost_price) values
 ('99999999-0000-0000-0000-000000000001','A no cost','11111111-1111-1111-1111-111111111111',null),
 ('99999999-0000-0000-0000-000000000002','B prod','22222222-2222-2222-2222-222222222222',null),
 ('99999999-0000-0000-0000-000000000003','A cost 4','11111111-1111-1111-1111-111111111111',4);
