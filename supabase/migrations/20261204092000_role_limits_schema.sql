-- 20261204092000_role_limits_schema.sql
-- Groundwork for the limits screen. Additive and empty: no number is written anywhere.
-- An empty (NULL) limit means no limit is enforced - that is the documented behaviour.
-- Existing columns max_discount_percentage / max_invoice_amount carried numeric defaults
-- (100 / 999999999) that looked like real limits; their defaults are dropped so a blank
-- row is genuinely blank. role_limits has zero rows, so nothing changes for any user.
alter table public.role_limits alter column max_discount_percentage drop default;
alter table public.role_limits alter column max_credit_limit drop default;
alter table public.role_limits alter column max_invoice_amount drop default;
alter table public.role_limits alter column max_daily_transactions drop default;
alter table public.role_limits alter column max_refund_amount drop default;

alter table public.role_limits add column if not exists max_stock_adjustment numeric;
alter table public.role_limits add column if not exists max_treasury_disbursement numeric;
alter table public.role_limits add column if not exists approval_threshold numeric;

comment on column public.role_limits.max_stock_adjustment is
  'أقصى قيمة تعديل مخزون مسموح بها للدور. فارغ = مفيش حد مفروض.';
comment on column public.role_limits.max_treasury_disbursement is
  'أقصى مبلغ صرف من الخزينة للدور. فارغ = مفيش حد مفروض.';
comment on column public.role_limits.approval_threshold is
  'المبلغ اللي فوقه المستند يحتاج اعتماد بدل التأكيد المباشر. فارغ = مفيش حد مفروض.';

-- Behaviour when a limit is crossed, per limit, editable from the screen:
-- approve = the document goes to approval, block = the action is refused.
alter table public.role_limits add column if not exists limit_enforcement jsonb not null default
  '{"max_discount_percentage":"approve","max_invoice_amount":"approve","max_stock_adjustment":"approve","approval_threshold":"approve","max_treasury_disbursement":"block"}'::jsonb;
