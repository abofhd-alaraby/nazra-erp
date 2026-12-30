-- 20261230190700 · حماية product_cost_history: RLS وسياسات ومنح محصورة
--
-- الحارس `scripts/audits/check-tenant-guard.mjs` بيفشل أي جدول في public فيه
-- tenant_id ومش محمي. الجدول ده بيكتبه تريجر فقط، فالمطلوب:
--   • القراءة: authenticated، معزولة بالشركة.
--   • الكتابة: service_role فقط — مسحوبة من authenticated وanon.
--   • truncate: مسحوب من الاتنين.
-- التصنيف اللي الحارس بيقبله للكتابة هو 'privilege' (مفيش صلاحية)،
-- وللقراءة 'rls_isolation' (سياسة بتقارن الشركة بالجلسة).
--
-- لا BEGIN/COMMIT هنا.

alter table public.product_cost_history enable row level security;

revoke all on public.product_cost_history from anon;
revoke all on public.product_cost_history from authenticated;
grant select on public.product_cost_history to authenticated;
grant all on public.product_cost_history to service_role;

drop policy if exists product_cost_history_select_tenant on public.product_cost_history;
create policy product_cost_history_select_tenant
  on public.product_cost_history
  for select
  to authenticated
  using (tenant_id = public.get_current_tenant());

drop policy if exists product_cost_history_write_service on public.product_cost_history;
create policy product_cost_history_write_service
  on public.product_cost_history
  for all
  to service_role
  using (true)
  with check (true);

do $gate$
declare _rls boolean; _pol int; _sel boolean; _ins boolean; _trunc boolean;
begin
  select relrowsecurity into _rls from pg_class where oid='public.product_cost_history'::regclass;
  select count(*) into _pol from pg_policy where polrelid='public.product_cost_history'::regclass;
  select has_table_privilege('authenticated','public.product_cost_history','select') into _sel;
  select has_table_privilege('authenticated','public.product_cost_history','insert') into _ins;
  select has_table_privilege('authenticated','public.product_cost_history','truncate') into _trunc;
  raise notice 'G7 — RLS: % · سياسات: % · قراءة authenticated: % · كتابة authenticated: % · truncate: % [%]',
    _rls, _pol, _sel, _ins, _trunc,
    case when _rls and _pol >= 2 and _sel and not _ins and not _trunc then 'PASS' else 'FAIL' end;
  if not (_rls and _pol >= 2 and _sel and not _ins and not _trunc) then
    raise exception 'ACCEPTANCE_FAILED: G7';
  end if;
end
$gate$;
