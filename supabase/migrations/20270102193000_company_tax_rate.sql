-- 20270102193000_company_tax_rate.sql
--
-- الغرض: نسبة الضريبة تبقى بيانات شركة، مش رقم مثبت في كود الشاشة.
-- القياس على المنشورة: مفيش عمود نسبة ضريبة في أي جدول، و٢٢٨ من ٢٢٨ فاتورة
-- عليها ضريبة، والنسبة ٠٫١٤ مثبتة في كود الواجهة (InvoiceV5Page · useInvoiceV5Items).
--
-- اللي بتعمله الحزمة:
--   ١) company_settings.tax_rate — numeric(5,2) nullable، **بلا قيمة افتراضية**،
--      بقيد ٠..١٠٠. أي شركة جديدة بتتولد بلا نسبة.
--   ٢) public.company_tax_rate(_tenant_id) — قراءة النسبة (null لو مش محددة).
--   ٣) حارس على حفظ الفواتير وفواتير المشتريات: مستند عليه ضريبة وشركته بلا نسبة
--      = مرفوض برسالة عربية. الحفظ بدون ضريبة (٠) مسموح.
--   ٤) حارس على سطور القيود: أي سطر على حساب ضريبة (VAT_PAYABLE/VAT_RECEIVABLE)
--      وشركته بلا نسبة = الترحيل مرفوض، مهما كان مسار الترحيل.
--
-- مفيش كتابة على المنشورة من الملف ده.

-- ١) العمود
do $col$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'company_settings'
                    and column_name = 'tax_rate') then
    alter table public.company_settings add column tax_rate numeric(5,2);
  end if;
end
$col$;

do $chk$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.company_settings'::regclass
                    and conname = 'company_settings_tax_rate_chk') then
    alter table public.company_settings
      add constraint company_settings_tax_rate_chk
      check (tax_rate is null or (tax_rate >= 0 and tax_rate <= 100));
  end if;
end
$chk$;

comment on column public.company_settings.tax_rate is
  'نسبة ضريبة القيمة المضافة للشركة بالنسبة المئوية (مثال 14). NULL = غير محددة، والترحيل ممنوع.';

-- ٢) قراءة النسبة
create or replace function public.company_tax_rate(_tenant_id uuid default null)
returns numeric
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select cs.tax_rate
    from public.company_settings cs
   where cs.tenant_id = coalesce(_tenant_id, public.get_current_tenant())
   limit 1;
$function$;

revoke all on function public.company_tax_rate(uuid) from public, anon;
grant execute on function public.company_tax_rate(uuid) to authenticated, service_role;

-- ٣) حارس حفظ المستندات: ضريبة على مستند وشركة بلا نسبة = مرفوض
create or replace function private.guard_document_tax_rate()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if coalesce(NEW.tax_amount, 0) <> 0 and public.company_tax_rate(NEW.tenant_id) is null then
    raise exception 'TAX_RATE_UNDEFINED: نسبة الضريبة غير محددة لهذه الشركة — المستند عليه ضريبة % ومفيش نسبة معتمدة.',
      NEW.tax_amount
      using errcode = '42501',
            hint = 'حدّد نسبة الضريبة في إعدادات الشركة، أو احفظ المستند بدون ضريبة (٠).';
  end if;
  return NEW;
end
$function$;

revoke all on function private.guard_document_tax_rate() from public, anon, authenticated;

drop trigger if exists trg_invoices_tax_rate on public.invoices;
create trigger trg_invoices_tax_rate
  before insert or update of tax_amount, tenant_id on public.invoices
  for each row execute function private.guard_document_tax_rate();

drop trigger if exists trg_purchase_invoices_tax_rate on public.purchase_invoices;
create trigger trg_purchase_invoices_tax_rate
  before insert or update of tax_amount, tenant_id on public.purchase_invoices
  for each row execute function private.guard_document_tax_rate();

-- ٤) حارس سطور القيود: أي سطر على حساب ضريبة وشركة بلا نسبة = الترحيل مرفوض
create or replace function private.guard_vat_posting_rate()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  _is_vat boolean;
begin
  select exists (
    select 1 from public.posting_account_map m
     where m.tenant_id = NEW.tenant_id
       and m.account_id = NEW.account_id
       and m.posting_key in ('VAT_PAYABLE', 'VAT_RECEIVABLE')
  ) into _is_vat;

  if _is_vat and public.company_tax_rate(NEW.tenant_id) is null then
    raise exception 'TAX_RATE_UNDEFINED: سطر ضريبة على قيد لشركة نسبة ضريبتها غير محددة — الترحيل ممنوع.'
      using errcode = '42501',
            hint = 'حدّد نسبة الضريبة في إعدادات الشركة الأول، وبعدها أعد الترحيل.';
  end if;

  return NEW;
end
$function$;

revoke all on function private.guard_vat_posting_rate() from public, anon, authenticated;

drop trigger if exists trg_journal_entries_vat_rate on public.journal_entries;
create trigger trg_journal_entries_vat_rate
  before insert on public.journal_entries
  for each row execute function private.guard_vat_posting_rate();

do $post$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'company_settings'
                    and column_name = 'tax_rate' and column_default is null and is_nullable = 'YES') then
    raise exception 'TAXRATE_POST: العمود مش بالشكل المطلوب (nullable بلا افتراضي)';
  end if;
  raise notice 'TAXRATE: العمود والحارسين اتطبقوا';
end
$post$;
