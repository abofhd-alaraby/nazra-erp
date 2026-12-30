-- 20261229143000_ulo_suspended_cleared_columns.sql
-- ============================================================================
-- سبب الملف: `public.check_financial_limit` بتقرا `suspended_at` من
-- `public.user_limit_overrides`، والعمود مش موجود في أي ميجريشن في الريبو.
-- مقاس على بناء نضيف (327/327): أول `insert` في `public.customers` بيرمي
--   42501/42703: column "suspended_at" does not exist
-- من التريجر `ulim_guard_customer_credit_ceiling` → `check_financial_limit`.
-- يعني على أي تثبيت من الريبو **إنشاء عميل مستحيل**، مش قيد مرفوض — عميل جديد
-- أصلاً مش بيتعمل.
--
-- التعريفات مسحوبة من الكتالوج الحيّ بالحرف (2026-12-29):
--   suspended_at  timestamp with time zone  nullable  بلا default
--   cleared_at    timestamp with time zone  nullable  بلا default
-- والاتنين موجودين على المنشورة ومش موجودين في الريبو.
--
-- الترتيب: الملف بعد آخر ميجريشن موجودة (20261229021000)، ومش بيلمس أي ميجريشن
-- قديمة في مكانها.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table public.user_limit_overrides add column if not exists suspended_at timestamptz;
alter table public.user_limit_overrides add column if not exists cleared_at   timestamptz;

comment on column public.user_limit_overrides.suspended_at is
  'إيقاف مؤقت لحدود المستخدم: check_financial_limit بترجّع false لأي مبلغ موجب لو العمود مش NULL. مسحوب من المنشورة 2026-12-29.';
comment on column public.user_limit_overrides.cleared_at is
  'وقت رفع الإيقاف. مسحوب من المنشورة 2026-12-29.';

-- فحص: الجملة اللي الدالة بتنفّذها بتتخطّط من غير خطأ (مش بس العمود موجود).
do $probe$
declare _n int;
begin
  select count(*) into _n
    from (select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
            from public.user_limit_overrides limit 0) q;
  if _n <> 0 then
    raise exception 'ULO_COLS_PROBE: الاستعلام رجّع صفوف (%)', _n;
  end if;

  begin
    perform 1 from public.user_limit_overrides where cleared_at is not null limit 0;
  exception when undefined_column then
    raise exception 'ULO_COLS_PROBE: cleared_at لسه مش موجود';
  end;

  raise notice 'user_limit_overrides: suspended_at + cleared_at موجودين · جملة check_financial_limit بتتخطّط';
end $probe$;
