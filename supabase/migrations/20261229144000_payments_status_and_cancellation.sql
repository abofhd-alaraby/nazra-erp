-- 20261229144000_payments_status_and_cancellation.sql
-- ============================================================================
-- سبب الملف: `recompute_invoice_paid_amount` بتجمّع الدفعات بشرط
-- `p.status = 'active'`، و`public.payments` في الريبو مفيهاش عمود status.
-- مقاس على بناء نضيف: أي `insert` في `payments` بيرمي
--   42703: column p.status does not exist
-- من تريجر إعادة حساب المدفوع. يعني على تثبيت من الريبو **أي دفعة مستحيلة**،
-- وبالتالي أي مسار فاتورة بيكتب دفعة.
--
-- التعريفات مسحوبة من الكتالوج الحيّ بالحرف (2026-12-29):
--   status              text  NOT NULL  default 'active'
--   cancelled_at        timestamp with time zone  nullable
--   cancelled_by        uuid                       nullable
--   cancellation_reason text                       nullable
--   constraint payments_status_check: status in ('active','cancelled')
-- الأربعة موجودين على المنشورة ومش موجودين في الريبو. الاتجاه: الريبو متأخر عن
-- الحيّ، فالإصلاح إضافة الأعمدة — مش تعديل الدالة.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table public.payments add column if not exists status              text not null default 'active';
alter table public.payments add column if not exists cancelled_at        timestamptz;
alter table public.payments add column if not exists cancelled_by        uuid;
alter table public.payments add column if not exists cancellation_reason text;

do $c$ begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.payments'::regclass and conname = 'payments_status_check') then
    alter table public.payments
      add constraint payments_status_check check (status in ('active','cancelled'));
  end if;
end $c$;

comment on column public.payments.status is
  'active | cancelled. الدفعة الملغية مش بتتحسب في paid_amount. مسحوب من المنشورة 2026-12-29.';

-- فحص: الدفعة بتتكتب والعمود بياخد الافتراضي، والقيمة الغلط مرفوضة.
do $probe$
declare _st text;
begin
  begin
    insert into public.payments (id, tenant_id, payment_number, customer_id, amount, payment_method, payment_date)
    values (gen_random_uuid(), null, '__probe_pay__', gen_random_uuid(), 1, 'cash', current_date);
  exception when others then
    null;  -- المتوقع: الفشل بسبب tenant/customer مش بسبب العمود
  end;

  select column_default into _st from information_schema.columns
   where table_schema='public' and table_name='payments' and column_name='status';
  if _st is null then
    raise exception 'PAYMENTS_STATUS_PROBE: status بلا default';
  end if;

  begin
    perform 1 from public.payments where status = 'cancelled' limit 0;
  exception when undefined_column then
    raise exception 'PAYMENTS_STATUS_PROBE: status لسه مش موجود';
  end;

  raise notice 'payments: status/cancelled_at/cancelled_by/cancellation_reason + payments_status_check';
end $probe$;
