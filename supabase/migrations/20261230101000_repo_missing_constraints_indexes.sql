-- 20261230101000_repo_missing_constraints_indexes
-- قيود وفهارس موجودة على الشغّالة ومش موجودة في الريبو.
-- مأخوذة حرفيًا من كتالوج الشغّالة:
--   chart_of_accounts_code_key = UNIQUE (tenant_id, code)  على public.chart_of_accounts
--   idx_invoices_warehouse     = btree (warehouse_id)      على public.invoices
--
-- custom_roles_name_key = UNIQUE (name) **مش في الملف ده**: البناء فيه 6 أسماء
-- أدوار مكررة (الدور نفسه على أكتر من شركة)، والقيد هيفشل. مستني قرار.
-- (الملف قابل للزيادة بالقيد بعد القرار.)

-- 1) unique على (tenant_id, code) في دليل الحسابات
do $c$
begin
  if not exists (
    select 1 from pg_constraint
     where conname = 'chart_of_accounts_code_key'
       and conrelid = 'public.chart_of_accounts'::regclass
  ) then
    if exists (
      select 1 from public.chart_of_accounts
       group by tenant_id, code having count(*) > 1
    ) then
      raise exception 'chart_of_accounts فيه (tenant_id, code) مكرر — مش هنقدر نحط chart_of_accounts_code_key';
    end if;
    alter table public.chart_of_accounts
      add constraint chart_of_accounts_code_key unique (tenant_id, code);
  end if;
end
$c$;

-- 2) فهرس على مخزن الفاتورة
create index if not exists idx_invoices_warehouse
  on public.invoices using btree (warehouse_id);
