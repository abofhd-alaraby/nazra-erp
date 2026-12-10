-- 20261210140000_restore_missing_constraints_and_ulo_rls.sql · sha256(lines 2..N) = 34282323ad0ce56bfb5ccbb0856bf7acded307521c038df02b5b8219c7555f59
--
-- بيعيد على main أربع حمايات موجودة على القاعدة المنشورة ومش في أي ترحيل:
--   invoices_warehouse_id_fkey · idx_invoices_warehouse · payments_amount_positive · invoices_approval_source_check
-- وبيقفل drift أخطر: public.user_limit_overrides كان relrowsecurity = false و0 policies على main،
-- وعلى المنشورة relrowsecurity = true + السياسيتين ulo_select_self_or_admin و ulo_write_admin.
--
-- المصدر: التعريفات مقروءة من القاعدة المنشورة (pg_get_constraintdef / pg_get_indexdef / pg_policies).
-- idempotent: كل قيد/فهرس بيتعمل بس لو مش موجود، والسياسيتين drop + create.
-- مش بيمسح ولا بيعدّل بيانات، ومش بيلمس tenant_id ولا NOT NULL.
-- بلوك التحقق في الآخر بيقارن md5 التعريف المنزَّل بالتعريف المقيس من المنشورة، وبيرمي exception لو اختلف.

BEGIN;

do $c$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.invoices'::regclass and conname = 'invoices_warehouse_id_fkey'
  ) then
    alter table public.invoices
      add constraint invoices_warehouse_id_fkey
      foreign key (warehouse_id) references public.warehouses(id) on delete restrict;
  end if;
end
$c$;

create index if not exists idx_invoices_warehouse
  on public.invoices using btree (warehouse_id);

do $c$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.payments'::regclass and conname = 'payments_amount_positive'
  ) then
    alter table public.payments
      add constraint payments_amount_positive check (amount > 0);
  end if;
end
$c$;

do $c$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.invoices'::regclass and conname = 'invoices_approval_source_check'
  ) then
    alter table public.invoices
      add constraint invoices_approval_source_check
      check (((approval_source IS NULL) OR (approval_source = ANY (ARRAY['auto'::text, 'manual'::text]))));
  end if;
end
$c$;

alter table public.user_limit_overrides enable row level security;

drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides
  for select to public
  using ((tenant_id = get_current_tenant()) AND ((user_id = auth.uid()) OR has_role(auth.uid(), 'admin'::app_role)));

drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides
  for all to public
  using (has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant()))
  with check (has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant()));

do $v$
declare
  v text;
  n int;
begin
  select md5(replace(pg_get_constraintdef(oid), ' ', '')) into v
    from pg_constraint
   where conrelid = 'public.invoices'::regclass and conname = 'invoices_warehouse_id_fkey';
  if v is distinct from '681f0cffa137317b880a85cf9e90fb41' then
    raise exception 'VERIFY invoices_warehouse_id_fkey: got %', coalesce(v, 'MISSING');
  end if;

  select md5(replace(pg_get_indexdef('public.idx_invoices_warehouse'::regclass), ' ', '')) into v;
  if v is distinct from '148c85a1649fc00a038b6a69055d5a5e' then
    raise exception 'VERIFY idx_invoices_warehouse: got %', coalesce(v, 'MISSING');
  end if;

  select md5(replace(pg_get_constraintdef(oid), ' ', '')) into v
    from pg_constraint
   where conrelid = 'public.payments'::regclass and conname = 'payments_amount_positive';
  if v is distinct from '2eed0cb9a69f825e6dc9717c89115475' then
    raise exception 'VERIFY payments_amount_positive: got %', coalesce(v, 'MISSING');
  end if;

  select md5(replace(pg_get_constraintdef(oid), ' ', '')) into v
    from pg_constraint
   where conrelid = 'public.invoices'::regclass and conname = 'invoices_approval_source_check';
  if v is distinct from 'd4fc56cec1980861b2dfc0985ae132ac' then
    raise exception 'VERIFY invoices_approval_source_check: got %', coalesce(v, 'MISSING');
  end if;

  select relrowsecurity into v from pg_class where oid = 'public.user_limit_overrides'::regclass;
  if v is distinct from 'true' then
    raise exception 'VERIFY user_limit_overrides relrowsecurity: got %', coalesce(v, 'MISSING');
  end if;

  select count(*) into n from pg_policies
   where schemaname = 'public' and tablename = 'user_limit_overrides';
  if n <> 2 then
    raise exception 'VERIFY user_limit_overrides policy count: got %', n;
  end if;

  select md5(replace(coalesce(qual, ''), ' ', '') || '|' || replace(coalesce(with_check, ''), ' ', '')) into v
    from pg_policies
   where schemaname = 'public' and tablename = 'user_limit_overrides' and policyname = 'ulo_select_self_or_admin';
  if v is distinct from '3f7328876180f1b3c54db8390396aa0f' then
    raise exception 'VERIFY ulo_select_self_or_admin: got %', coalesce(v, 'MISSING');
  end if;

  select md5(replace(coalesce(qual, ''), ' ', '') || '|' || replace(coalesce(with_check, ''), ' ', '')) into v
    from pg_policies
   where schemaname = 'public' and tablename = 'user_limit_overrides' and policyname = 'ulo_write_admin';
  if v is distinct from 'a22ba037196a1a91b0eca03fcc4343db' then
    raise exception 'VERIFY ulo_write_admin: got %', coalesce(v, 'MISSING');
  end if;

  raise notice 'VERIFY ok: fk + index + 2 checks + rls + 2 policies, all md5 match the published definitions';
end
$v$;

COMMIT;
