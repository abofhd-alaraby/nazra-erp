-- 20261229230000_vat_rate_company_setting.sql
-- ============================================================================
-- VAT-RATE-001 — معدل ضريبة القيمة المضافة يبقى إعدادًا على الشركة، ولقطة على الفاتورة.
--
-- القرار: محمد، 2026-12-29 «لا خليه إعداد قابل للتغيير» (على اقتراح «ضريبة القيمة
-- المضافة تبقى إعدادًا للشركة»). الحزمة دي هي الجزء اللي على القاعدة بس.
--
-- اللي بتعمله:
--   1. company_settings.vat_rate — معدل لكل شركة، بلا افتراضي. صفر = غير مسجلة.
--   2. invoices.tax_rate — لقطة المعدل وقت الإصدار، بتتعبى من إعداد الشركة.
--
-- اللي مش بتعمله (مقصود):
--   * مفيش تغيير على أي فاتورة موجودة. الأرقام والقيد زي ما هما.
--   * مفيش أي تعديل على دوال الترحيل. post_document_atomic بيتخطى السطور بمبلغ صفر
--     أصلًا (السطر 155 في 20261228140000)، فسطر 2120 بيختفي لما الضريبة صفر من غير
--     أي كود جديد. التفصيل والقياس في README.
--   * الحزمة لوحدها مش بتغيّر أي رقم: مفيش حاجة بتقرا العمود لسه. الشاشة هي اللي
--     بتحسب ١٤٪ في الكود، وتغييرها PR مرافق مش داخل الحزمة.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) معدل الشركة
--    بلا افتراضي، وبلا NOT NULL، عن قصد: مفيش رقم صامت.
--      * افتراضي ١٤ بيخلّي شركة غير مسجلة تحمّل ضريبة غلط بصمت.
--      * افتراضي صفر بيخلّي شركة مسجلة ماتحصّلش ضريبة مستحقة.
--    الاتنين غلط قانوني، والفرق بينهم بس مين اللي هيدفع التمن. فالحقل بيتطلب
--    وقت تجهيز الشركة، والفاتورة بتترفض قبل ما يتحدد (البند ٣).
--    الشركات الموجودة بتتعبى ١٤ في نفس الملف، لأن ده اللي الكود أنتجه فعلًا.
-- ---------------------------------------------------------------------------
alter table public.company_settings
  add column if not exists vat_rate numeric(5,2);

do $chk$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.company_settings'::regclass
       and conname  = 'company_settings_vat_rate_range'
  ) then
    alter table public.company_settings
      add constraint company_settings_vat_rate_range
      check (vat_rate is null or (vat_rate >= 0 and vat_rate <= 100));
  end if;
end $chk$;

comment on column public.company_settings.vat_rate is
  'معدل ضريبة القيمة المضافة للشركة بالنسبة المئوية. بلا افتراضي: بيتحدد في تجهيز الشركة. صفر = غير مسجلة. NULL = ماتحددش، والفاتورة بتترفض.';

-- تعبئة تاريخية للشركات الموجودة: ١٤ هو اللي الكود أنتجه فعلًا (InvoiceV5Page.tsx:66
-- وuseInvoiceV5Items.ts:157) أو صفر. ده تحديث لمرة واحدة، مش DEFAULT على العمود.
update public.company_settings set vat_rate = 14 where vat_rate is null;

-- ---------------------------------------------------------------------------
-- 2) لقطة المعدل على الفاتورة
--    الغرض: تغيير الإعداد بعدين مايغيّرش مستند اترسل. مش عمود محسوب.
-- ---------------------------------------------------------------------------
alter table public.invoices
  add column if not exists tax_rate numeric(5,2);

comment on column public.invoices.tax_rate is
  'لقطة معدل الضريبة وقت إصدار الفاتورة. تغيير إعداد الشركة لا يغيّر فاتورة صادرة.';

-- تعبئة تاريخية: الكود ما أنتجش غير ١٤٪ (InvoiceV5Page.tsx:66 وuseInvoiceV5Items.ts:157)
-- أو صفر. الفواتير اللي دخلت يدوي بمعدل تاني بتاخد ١٤ هنا، وقائمة الاستثناءات
-- بيطلعها PREFLIGHT قبل التطبيق — التفصيل في README.
update public.invoices
   set tax_rate = case when coalesce(tax_amount, 0) = 0 then 0 else 14 end
 where tax_rate is null;

alter table public.invoices alter column tax_rate set not null;

-- ---------------------------------------------------------------------------
-- 3) اللقطة على الإدخال
--    BEFORE INSERT بس: الفاتورة المرحّلة ممنوع تتعدل أصلًا (trg_nz_doc_guard)،
--    فمفيش حالة شرعية لتغيير المعدل بعد الإصدار.
--    لو التطبيق بعت tax_rate بنفسه، قيمة التطبيق هي اللي تفضل.
-- ---------------------------------------------------------------------------
create or replace function private.invoice_tax_rate_snapshot()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $fn$
declare
  _rate numeric(5,2);
begin
  if new.tax_rate is not null then
    return new;
  end if;
  select cs.vat_rate into _rate
    from public.company_settings cs
   where cs.tenant_id = new.tenant_id;

  -- مفيش معدل = مفيش فاتورة. مش بنحط ١٤ بدلًا منه: ده بالظبط الرقم الصامت اللي
  -- القرار منعه. الشركة اللي معدلها NULL محتاجة خطوة تجهيز، والرسالة بتقول كده.
  if _rate is null then
    raise exception 'VAT_RATE_NOT_SET: الشركة % من غير معدل ضريبة محدد — محتاج يتحدد في إعدادات الشركة قبل أي فاتورة', new.tenant_id
      using errcode = 'check_violation';
  end if;

  new.tax_rate := _rate;
  return new;
end;
$fn$;

comment on function private.invoice_tax_rate_snapshot() is
  'BEFORE INSERT: ياخد معدل الضريبة من company_settings.vat_rate لنفس الشركة، ويحطه لقطة على الفاتورة. بيرفض الفاتورة (VAT_RATE_NOT_SET) لو الشركة من غير معدل.';

drop trigger if exists trg_nz_vat_rate_snapshot on public.invoices;
create trigger trg_nz_vat_rate_snapshot
  before insert on public.invoices
  for each row execute function private.invoice_tax_rate_snapshot();

-- ---------------------------------------------------------------------------
-- 4) تحقق ما بعد التنفيذ
-- ---------------------------------------------------------------------------
do $verify$
declare _rate_type text; _trg int; _nulls int;
begin
  select data_type into _rate_type from information_schema.columns
   where table_schema='public' and table_name='company_settings' and column_name='vat_rate';
  if _rate_type is null then
    raise exception 'VAT-RATE VERIFY FAILED: company_settings.vat_rate مش موجود';
  end if;

  select count(*) into _trg from pg_trigger
   where tgrelid = 'public.invoices'::regclass and tgname = 'trg_nz_vat_rate_snapshot' and not tgisinternal;
  if _trg <> 1 then
    raise exception 'VAT-RATE VERIFY FAILED: تريجر اللقطة مش متثبت (%)', _trg;
  end if;

  select count(*) into _nulls from public.invoices where tax_rate is null;
  if _nulls > 0 then
    raise exception 'VAT-RATE VERIFY FAILED: % فاتورة بلا لقطة معدل', _nulls;
  end if;

  select count(*) into _nulls from public.company_settings where vat_rate is null;
  if _nulls > 0 then
    raise exception 'VAT-RATE VERIFY FAILED: % شركة بلا معدل بعد التعبئة', _nulls;
  end if;

  raise notice 'VAT-RATE VERIFY | vat_rate=% | trigger=% | rows_without_rate=%', _rate_type, _trg, _nulls;
end $verify$;
