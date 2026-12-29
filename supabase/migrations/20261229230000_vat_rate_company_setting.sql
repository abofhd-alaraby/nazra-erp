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

alter table public.company_settings
  add column if not exists vat_rate_confirmed_at timestamptz;

comment on column public.company_settings.vat_rate_confirmed_at is
  'آخر مرة أكد فيها المستخدم إن المعدل الحالي صح. بيتصفّر تلقائيًا مع أي تغيير في المعدل.';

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
-- 3) تعريف واحد للحقل المالي
--    ⚠ ملاحظة مقصودة: private.doc_write_guard عنده تعريف تاني للحقول دي
--    (_state_cols)، وprivate.writer_allowlist عنده تعريف تالت لكل كاتب.
--    توحيد التلاتة بند مستقل باختبار تكافؤ سلوكي قبل/بعد — **مش في الحزمة دي**.
--    اللي هنا مستخدم في تريجر الضريبة بس، وبيقرا من مكان واحد عشان مايبقاش
--    عندنا تعريف رابع مكتوب جوه الدالة.
-- ---------------------------------------------------------------------------
create or replace function private.doc_financial_columns()
returns text[]
language sql
immutable
as $fn$
  select array[
    -- المبالغ
    'subtotal', 'discount_amount', 'tax_amount', 'total_amount', 'tax_rate',
    -- الدفع
    'payment_method', 'paid_amount', 'payment_status', 'due_date',
    -- الأطراف والربط
    'customer_id', 'order_id', 'invoice_date', 'tenant_id', 'created_by',
    -- حالة المستند
    'status', 'approval_status', 'approved_at', 'approved_by', 'approval_source',
    'submitted_at', 'rejection_reason'
  ]::text[]
$fn$;

comment on function private.doc_financial_columns() is
  'الحقول المالية في أي مستند. التعديل اللي بيمس واحدة منها مالي، واللي مايمسّهاش إداري. ⚠ تعريف تاني موجود في doc_write_guard._state_cols وwriter_allowlist — التوحيد بند مستقل.';

-- ---------------------------------------------------------------------------
-- 4) اللقطة والفحص
--    BEFORE INSERT OR UPDATE على الفواتير:
--    * الإعداد هو المرجع — الكاتب مايفرضش معدل.
--    * تعديل إداري بحت على فاتورة صادرة: بيعدي، والحقول المالية ما اتغيّرتش.
--    * تعديل مالي على فاتورة صادرة: بيتحقق.
--    * **مختلط (مالي + إداري) على فاتورة صادرة: يترفض كله.**
--    * تعديل مالي على مسودة: بيتحقق، والمختلط مسموح (محرر الفاتورة بيحفظ كل حاجة مرة واحدة).
-- ---------------------------------------------------------------------------
create or replace function private.invoice_tax_rate_snapshot()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $fn$
declare
  _rate        numeric(5,2);
  _net         numeric(15,2);
  _expected    numeric(15,2);
  _fin         text[] := private.doc_financial_columns();
  _tax         text[] := array['tax_amount','total_amount','tax_rate','approval_status'];
  _changed_all text[] := '{}';
  _changed_fin text[] := '{}';
  _changed_tax text[] := '{}';
  _issued      boolean := false;
begin
  if tg_op = 'UPDATE' then
    select coalesce(array_agg(k), '{}') into _changed_all
      from jsonb_object_keys(to_jsonb(new)) k
     where k <> 'updated_at'
       and (to_jsonb(old) -> k) is distinct from (to_jsonb(new) -> k);

    if cardinality(_changed_all) = 0 then
      return new;
    end if;

    _changed_fin := array(select unnest(_changed_all) intersect select unnest(_fin));
    _changed_tax := array(select unnest(_changed_all) intersect select unnest(_tax));

    -- تعديل إداري بحت: الحقول المالية زي ما هي.
    if cardinality(_changed_fin) = 0 then
      return new;
    end if;

    -- فاتورة صادرة + الطلب بيخلط مالي وإداري = رفض كامل.
    _issued := coalesce(old.approval_status, '') = 'approved';
    if _issued and cardinality(_changed_fin) < cardinality(_changed_all) then
      raise exception 'MIXED_ADMIN_AND_FINANCIAL: الطلب بيعدّل حقول مالية (%) وحقول غير مالية (%) في نفس الوقت — افصلهم: التعديل المالي له مساره', array_to_string(_changed_fin, ','), array_to_string(ARRAY(select unnest(_changed_all) except select unnest(_fin)), ',')
        using errcode = 'check_violation';
    end if;

    -- مالي بس ومش ضريبي (مدفوعات، استحقاق…): الضريبة ما اتغيّرتش.
    if cardinality(_changed_tax) = 0 then
      return new;
    end if;
  end if;

  -- ١) الإعداد هو المرجع دايمًا.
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

  -- ٢) صفر معناه صفر.
  if new.tax_rate = 0 and coalesce(new.tax_amount, 0) <> 0 then
    raise exception 'VAT_RATE_ZERO_WITH_AMOUNT: معدل الضريبة صفر والمبلغ المخزّن % — الصف بيكدب على نفسه', new.tax_amount
      using errcode = 'check_violation';
  end if;

  -- ٣) الاتساق: الضريبة = تقريب(صافي × المعدل)، والصافي = الإجمالي − الضريبة.
  --    التسامح قرش واحد: الكود بيحسب بـJS والقاعدة بـnumeric، والقياس على ٣٥٠٠ حالة
  --    طلّع أقصى فرق ٠٫٠١ بالظبط في كل المعدلات. الغلط الحقيقي أبعد من كده بكتير.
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
  'BEFORE INSERT/UPDATE على invoices: الإعداد هو المرجع · بيرفض المعدل المختلف والصف المتضارب والمختلط على فاتورة صادرة. أكواد الرفض: VAT_RATE_NOT_SET · VAT_RATE_NOT_AUTHORITATIVE · VAT_RATE_ZERO_WITH_AMOUNT · VAT_AMOUNT_MISMATCH · MIXED_ADMIN_AND_FINANCIAL.';

drop trigger if exists trg_nz_vat_rate_snapshot on public.invoices;
create trigger trg_nz_vat_rate_snapshot
  before insert or update on public.invoices
  for each row execute function private.invoice_tax_rate_snapshot();

-- ---------------------------------------------------------------------------
-- 5) أي تغيير في معدل الشركة بيلغي التأكيد السابق
--    عشان التنبيه يرجع يظهر لحد ما حد يبص على المعدل الجديد ويأكده.
-- ---------------------------------------------------------------------------
create or replace function private.company_vat_rate_reset_confirmation()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'private', 'pg_temp'
as $fn$
begin
  if new.vat_rate is distinct from old.vat_rate then
    new.vat_rate_confirmed_at := null;
  end if;
  return new;
end;
$fn$;

drop trigger if exists trg_nz_vat_rate_confirmation on public.company_settings;
create trigger trg_nz_vat_rate_confirmation
  before update on public.company_settings
  for each row execute function private.company_vat_rate_reset_confirmation();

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

  if to_regprocedure('private.doc_financial_columns()') is null then
    raise exception 'VAT-RATE VERIFY FAILED: private.doc_financial_columns مش موجود';
  end if;

  select count(*) into _trg from pg_trigger
   where tgrelid = 'public.company_settings'::regclass and tgname = 'trg_nz_vat_rate_confirmation' and not tgisinternal;
  if _trg <> 1 then
    raise exception 'VAT-RATE VERIFY FAILED: تريجر تأكيد المعدل مش متثبت (%)', _trg;
  end if;

  select count(*) into _nulls from public.company_settings where vat_rate is null;
  if _nulls > 0 then
    raise exception 'VAT-RATE VERIFY FAILED: % شركة بلا معدل بعد التعبئة', _nulls;
  end if;

  raise notice 'VAT-RATE VERIFY | vat_rate=% | trigger=% | companies_without_rate=%', _rate_type, _trg, _nulls;
end $verify$;
