-- 20261230071000_deployed_only_constraints.sql
-- ============================================================================
-- سبب الملف: 11 قيد موجودين على المنشورة ومش في الريبو. أي بناء من الصفر
-- بيفقدهم، فالقاعدة الجديدة بتتولد بلا حماية اللي بتشتغل فعلًا.
--
-- **والفرق بينهم مهم، ومكتوب على كل واحد:**
--   6 حماية حقيقية (protect) — 2 على payments، و2 على سجل الترحيل والفواتير،
--     و1 على مفاتيح الترحيل، و1 تكامل مرجعي على invoices.warehouse_id.
--   5 بنية (struct) — مفاتيح أساسية وقيد مرحلة. مش بتمنع غلط، بتمنع تكرار.
--
-- والفرق مش شكلي: القيد اللي بيمنع `amount <= 0` بيمنع دفعة مش حقيقية،
-- والمفتاح الأساسي بيمنع صفين بنفس الـid. الأول حماية، والتاني شرط تخزين.
--
-- كل قيد بيتضاف بس لو الجدول موجود — جدولين منهم (`money_gate_baseline`,
-- `_backfill_20261205_sales_role`) مش في الريبو، فالحزمة ما بتفشلش على بناء
-- من الصفر بلا الجدولين، وبتطبع `notice` بيهم بدل ما تتخطاهم بصمت.
--
-- على المنشورة: كلهم موجودين، فالحزمة no-op.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================


-- [protect] payments_amount_positive
-- حماية فلوس: دفعة بمبلغ صفر أو سالب مش بتتسجل.
do $c$
begin
  if to_regclass('public.payments') is null then
    raise notice 'CON11_SKIPPED: public.payments مش موجود — payments_amount_positive مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.payments'::regclass and conname = 'payments_amount_positive') then
    return;
  end if;
  execute format($fmt$alter table public.payments add constraint %I CHECK ((amount > (0)::numeric))$fmt$, 'payments_amount_positive');
end
$c$;

-- [protect] payments_status_check
-- حماية فلوس: حالة الدفعة محصورة في قيمتين — أي حالة تانية بتكسر تقارير المطابقة.
do $c$
begin
  if to_regclass('public.payments') is null then
    raise notice 'CON11_SKIPPED: public.payments مش موجود — payments_status_check مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.payments'::regclass and conname = 'payments_status_check') then
    return;
  end if;
  execute format($fmt$alter table public.payments add constraint %I CHECK ((status = ANY (ARRAY['active'::text, 'cancelled'::text])))$fmt$, 'payments_status_check');
end
$c$;

-- [protect] dpl_status_allowed
-- حماية دليل: سجل الترحيل بيقول الحقيقة بحالة من ستة معروفة.
do $c$
begin
  if to_regclass('public.document_posting_log') is null then
    raise notice 'CON11_SKIPPED: public.document_posting_log مش موجود — dpl_status_allowed مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.document_posting_log'::regclass and conname = 'dpl_status_allowed') then
    return;
  end if;
  execute format($fmt$alter table public.document_posting_log add constraint %I CHECK ((status = ANY (ARRAY['posted'::text, 'failed'::text, 'unknown'::text, 'saved_not_posted'::text, 'corrected'::text, 'skipped'::text])))$fmt$, 'dpl_status_allowed');
end
$c$;

-- [protect] invoices_approval_source_check
-- حماية: مصدر الاعتماد auto أو manual — مش نص حر.
do $c$
begin
  if to_regclass('public.invoices') is null then
    raise notice 'CON11_SKIPPED: public.invoices مش موجود — invoices_approval_source_check مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.invoices'::regclass and conname = 'invoices_approval_source_check') then
    return;
  end if;
  execute format($fmt$alter table public.invoices add constraint %I CHECK (((approval_source IS NULL) OR (approval_source = ANY (ARRAY['auto'::text, 'manual'::text]))))$fmt$, 'invoices_approval_source_check');
end
$c$;

-- [protect] posting_account_map_key_chk
-- حماية: مفاتيح الترحيل محصورة في 14 — مفتاح مخترع بيموّه حساب.
do $c$
begin
  if to_regclass('public.posting_account_map') is null then
    raise notice 'CON11_SKIPPED: public.posting_account_map مش موجود — posting_account_map_key_chk مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.posting_account_map'::regclass and conname = 'posting_account_map_key_chk') then
    return;
  end if;
  execute format($fmt$alter table public.posting_account_map add constraint %I CHECK ((posting_key = ANY (ARRAY['AP'::text, 'AR'::text, 'BANK'::text, 'CASH'::text, 'COGS'::text, 'EXPENSE_DEFAULT'::text, 'GR_IR'::text, 'GR_IR_CLEARING'::text, 'INVENTORY'::text, 'REVENUE'::text, 'SALES_DISCOUNT'::text, 'SALES_RETURNS'::text, 'VAT_PAYABLE'::text, 'VAT_RECEIVABLE'::text])))$fmt$, 'posting_account_map_key_chk');
end
$c$;

-- [protect] invoices_warehouse_id_fkey
-- تكامل مرجعي: مخزن مش موجود مش بيتسند، ومخزن مستخدم مش بيتمسح.
do $c$
begin
  if to_regclass('public.invoices') is null then
    raise notice 'CON11_SKIPPED: public.invoices مش موجود — invoices_warehouse_id_fkey مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.invoices'::regclass and conname = 'invoices_warehouse_id_fkey') then
    return;
  end if;
  execute format($fmt$alter table public.invoices add constraint %I FOREIGN KEY (warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT$fmt$, 'invoices_warehouse_id_fkey');
end
$c$;

-- [struct] money_gate_baseline_single_row
-- بنية: الجدول صف واحد (id لازم true).
do $c$
begin
  if to_regclass('public.money_gate_baseline') is null then
    raise notice 'CON11_SKIPPED: public.money_gate_baseline مش موجود — money_gate_baseline_single_row مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.money_gate_baseline'::regclass and conname = 'money_gate_baseline_single_row') then
    return;
  end if;
  execute format($fmt$alter table public.money_gate_baseline add constraint %I CHECK (id)$fmt$, 'money_gate_baseline_single_row');
end
$c$;

-- [struct] money_gate_baseline_pkey
-- بنية: مفتاح أساسي.
do $c$
begin
  if to_regclass('public.money_gate_baseline') is null then
    raise notice 'CON11_SKIPPED: public.money_gate_baseline مش موجود — money_gate_baseline_pkey مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public.money_gate_baseline'::regclass and conname = 'money_gate_baseline_pkey') then
    return;
  end if;
  execute format($fmt$alter table public.money_gate_baseline add constraint %I PRIMARY KEY (id)$fmt$, 'money_gate_baseline_pkey');
end
$c$;

-- [struct] migration_log_phase_check
-- بنية: مراحل السجل.
do $c$
begin
  if to_regclass('private.migration_log') is null then
    raise notice 'CON11_SKIPPED: private.migration_log مش موجود — migration_log_phase_check مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'private.migration_log'::regclass and conname = 'migration_log_phase_check') then
    return;
  end if;
  execute format($fmt$alter table private.migration_log add constraint %I CHECK ((phase = ANY (ARRAY['before'::text, 'after'::text, 'rollback'::text])))$fmt$, 'migration_log_phase_check');
end
$c$;

-- [struct] migration_log_pkey
-- بنية: مفتاح أساسي.
do $c$
begin
  if to_regclass('private.migration_log') is null then
    raise notice 'CON11_SKIPPED: private.migration_log مش موجود — migration_log_pkey مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'private.migration_log'::regclass and conname = 'migration_log_pkey') then
    return;
  end if;
  execute format($fmt$alter table private.migration_log add constraint %I PRIMARY KEY (id)$fmt$, 'migration_log_pkey');
end
$c$;

-- [struct] _backfill_20261205_sales_role_pkey
-- بنية: مفتاح أساسي.
do $c$
begin
  if to_regclass('public._backfill_20261205_sales_role') is null then
    raise notice 'CON11_SKIPPED: public._backfill_20261205_sales_role مش موجود — _backfill_20261205_sales_role_pkey مش هيتضاف';
    return;
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'public._backfill_20261205_sales_role'::regclass and conname = '_backfill_20261205_sales_role_pkey') then
    return;
  end if;
  execute format($fmt$alter table public._backfill_20261205_sales_role add constraint %I PRIMARY KEY (user_role_id)$fmt$, '_backfill_20261205_sales_role_pkey');
end
$c$;

-- الفحص: القيود الستة الحامية لازم تكون موجودة لو جداولها موجودة.
do $probe$
declare
  _missing text := '';
  r record;
begin
  for r in
    select * from (values
      ('public','payments','payments_amount_positive'),
      ('public','payments','payments_status_check'),
      ('public','document_posting_log','dpl_status_allowed'),
      ('public','invoices','invoices_approval_source_check'),
      ('public','posting_account_map','posting_account_map_key_chk'),
      ('public','invoices','invoices_warehouse_id_fkey')
    ) v(sch, tbl, con)
  loop
    continue when to_regclass(r.sch || '.' || r.tbl) is null;
    if not exists (select 1 from pg_constraint
                    where conrelid = (r.sch || '.' || r.tbl)::regclass and conname = r.con) then
      _missing := _missing || case when _missing = '' then '' else ', ' end || r.tbl || '.' || r.con;
    end if;
  end loop;

  if _missing <> '' then
    raise exception 'CON11_PROBE_FAILED: قيود حامية ناقصة — %', _missing;
  end if;

  raise notice 'CON11: 6 قيود حامية موجودة على جداولها · 5 بنية';
end
$probe$;
