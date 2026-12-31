-- 20261231017400_company_tax_rate.rollback.sql
--
-- رجوع نسبة الضريبة: بيشيل الحارسين والعمود.
-- ⚠ لو فيه شركة اتحددت لها نسبة أو مستند اتحفظ بعد التطبيق، الرجوع بيمسح العمود
--   وبيضيع النسب. الملف بيرفض يشتغل لو فيه أي نسبة متسجلة — امسحها بنفسك الأول.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $guard$
declare
  v_n int;
begin
  select count(*) into v_n from public.company_settings where tax_rate is not null;
  if v_n > 0 then
    raise exception 'ROLLBACK_REFUSED: فيه % شركة بنسبة ضريبة متسجلة — الرجوع مش هيمسح بيانات', v_n;
  end if;

  drop trigger if exists trg_invoices_tax_rate on public.invoices;
  drop trigger if exists trg_purchase_invoices_tax_rate on public.purchase_invoices;
  drop trigger if exists trg_journal_entries_vat_rate on public.journal_entries;

  drop function if exists private.guard_vat_posting_rate();
  drop function if exists private.guard_document_tax_rate();
  drop function if exists public.company_tax_rate(uuid);

  alter table public.company_settings drop constraint if exists company_settings_tax_rate_chk;
  alter table public.company_settings drop column if exists tax_rate;

  raise notice 'ROLLBACK TAXRATE: الحارسين والعمود اتشالوا';
end
$guard$;
