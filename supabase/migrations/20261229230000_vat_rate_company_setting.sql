-- 20261229230000_vat_rate_company_setting.sql
-- ============================================================================
-- VAT-RATE-001 — معدل ضريبة القيمة المضافة يبقى إعدادًا على الشركة، ولقطة على الفاتورة.
--
-- القرار: محمد، 2026-12-29 «لا خليه إعداد قابل للتغيير» (على اقتراح «ضريبة القيمة
-- المضافة تبقى إعدادًا للشركة»). الحزمة دي هي الجزء اللي على القاعدة بس.
--
-- اللي بتعمله:
--   1. company_settings.vat_rate — معدل لكل شركة، بلا افتراضي. صفر = غير مسجلة.
--   2. invoices.tax_rate — لقطة المعدل وقت الإصدار، بيفرضها التريجر من إعداد الشركة.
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

-- مفيش تعبئة تاريخية للفواتير. معدل أي فاتورة سابقة **مجهول**، والعمود بيفضل NULL
-- لحد ما الفاتورة تتلمس ماليًا أو تتعاد طباعتها — والطباعة بتطلع المبلغ من غير
-- نسبة بدل ما تخترع رقم. العمود nullable عن قصد.

-- ---------------------------------------------------------------------------
-- 3) اللقطة على الإدخال والتعديل
--    BEFORE INSERT OR UPDATE: التطبيق القديم (اللي بيحسب ١٤ في الكود ومابيبعتش
--    tax_rate) ممكن يفضل شغال وقت الترحيل. القاعدة هي مصدر الحقيقة: بتاخد المعدل
--    من إعداد الشركة وتفحص إن المبلغ مطابق ليه، فالصف مايتخزنش وهو بيكدب على نفسه.
--    الفحص على التعديل بيشتغل بس لما أرقام الضريبة تتغيّر، عشان صف تاريخي
--    مايتقفلش بسبب تغيير حالة.
-- ---------------------------------------------------------------------------
create or replace function private.invoice_tax_rate_snapshot()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $fn$
declare
  _rate     numeric(5,2);
  _net      numeric(15,2);
  _expected numeric(15,2);
begin
  -- ٠) تعديل مش مالي ومش إصدار: الصف مايتلمسش. الفحص مش بيتشغّل على تاريخ
  --    المشروع (تغيير حالة إدارية، مبلغ مدفوع، ملاحظات…). لكن أي تعديل على أرقام
  --    الضريبة أو على حالة الاعتماد بيمر بالفحص كامل.
  if tg_op = 'UPDATE'
     and new.tax_amount      is not distinct from old.tax_amount
     and new.total_amount    is not distinct from old.total_amount
     and new.tax_rate        is not distinct from old.tax_rate
     and new.approval_status is not distinct from old.approval_status then
    return new;
  end if;

  -- ١) الإعداد هو المرجع دايمًا. الكاتب مايفرضش معدل من عنده.
  select cs.vat_rate into _rate
    from public.company_settings cs
   where cs.tenant_id = new.tenant_id;

  if _rate is null then
    raise exception 'VAT_RATE_NOT_SET: الشركة % من غير معدل ضريبة محدد — محتاج يتحدد في إعدادات الشركة قبل أي فاتورة', new.tenant_id
      using errcode = 'check_violation';
  end if;

  if new.tax_rate is not null and new.tax_rate is distinct from _rate then
    raise exception 'VAT_RATE_NOT_AUTHORITATIVE: معدل الفاتورة % مش معدل الشركة % — الإعداد هو المرجع، والكاتب مايفرضش معدل', new.tax_rate, _rate
      using errcode = 'check_violation';
  end if;

  new.tax_rate := _rate;

  -- ٢) صفر معناه صفر. الرسالة دي قبل فحص التقريب عشان تبقى مفهومة.
  if new.tax_rate = 0 and coalesce(new.tax_amount, 0) <> 0 then
    raise exception 'VAT_RATE_ZERO_WITH_AMOUNT: معدل الضريبة صفر والمبلغ المخزّن % — الصف بيكدب على نفسه', new.tax_amount
      using errcode = 'check_violation';
  end if;

  -- ٣) الاتساق: الضريبة = تقريب(صافي × المعدل). الصافي = الإجمالي − الضريبة،
  --    وده مستقل عن تعريف الخصم.
  --    التسامح قرش واحد عن قصد: الكود بيحسب بـJS، والقاعدة بـnumeric، والاتنين
  --    بيختلفوا في آخر قرش عند كسر نصف قرش بالظبط. القياس على ٣٥٠٠ حالة: أقصى
  --    فرق ٠٫٠١ جنيه بالظبط في كل المعدلات (٠٫٠٥ · ٠٫١٠ · ٠٫١٤ · ٠٫١٥).
  --    الغلط الحقيقي أبعد من قرش بكتير، فالفحص بيمسكه.
  _net      := coalesce(new.total_amount, 0) - coalesce(new.tax_amount, 0);
  _expected := round(_net * (new.tax_rate / 100), 2);

  if abs(coalesce(new.tax_amount, 0) - _expected) > 0.01 then
    raise exception 'VAT_AMOUNT_MISMATCH: الضريبة المخزّنة % مش مطابقة للمعدل % على صافي % (المتوقع %)', coalesce(new.tax_amount, 0), new.tax_rate, _net, _expected
      using errcode = 'check_violation';
  end if;

  return new;
end;
$fn$;

comment on function private.invoice_tax_rate_snapshot() is
  'BEFORE INSERT/UPDATE: الإعداد هو المرجع — بيفرض معدل الشركة، وبيرفض أي معدل مختلف، ويفحص اتساق المبلغ. أكواد الرفض: VAT_RATE_NOT_SET · VAT_RATE_NOT_AUTHORITATIVE · VAT_RATE_ZERO_WITH_AMOUNT · VAT_AMOUNT_MISMATCH.';

drop trigger if exists trg_nz_vat_rate_snapshot on public.invoices;
create trigger trg_nz_vat_rate_snapshot
  before insert or update on public.invoices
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

  select count(*) into _nulls from public.company_settings where vat_rate is null;
  if _nulls > 0 then
    raise exception 'VAT-RATE VERIFY FAILED: % شركة بلا معدل بعد التعبئة', _nulls;
  end if;

  raise notice 'VAT-RATE VERIFY | vat_rate=% | trigger=% | companies_without_rate=%', _rate_type, _trg, _nulls;
end $verify$;
