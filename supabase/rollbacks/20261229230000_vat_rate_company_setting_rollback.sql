-- 20261229230000_vat_rate_company_setting_rollback.sql
-- رجوع VAT-RATE-001.
--
-- تحذير ١: `drop column public.invoices.tax_rate` بيمسح كل لقطة معدل اتسجلت بعد
--           التطبيق. مفيش طريقة تسترجعها من هنا. خد نسخة قبل الرجوع:
--           copy (select id, tenant_id, invoice_number, tax_amount, tax_rate from public.invoices) to ...
-- تحذير ٢: `drop column public.company_settings.vat_rate` بيمسح معدل كل شركة.
--           أي شركة كانت على صفر بترجع لسلوك ١٤٪ اللي في الكود.
-- تحذير ٣: الرجوع مش بيرجّع أي فاتورة اتولدت بعد التطبيق لأرقامها القديمة — الأرقام
--           نفسها ما اتغيرتش أصلًا بالحزمة، فمفيش أرقام تُرجَّع.
-- ترتيب الرجوع: التريجر ثم الدالة ثم الأعمدة.

drop trigger if exists trg_nz_vat_rate_snapshot on public.invoices;
drop function if exists private.invoice_tax_rate_snapshot();

alter table public.invoices drop column if exists tax_rate;

alter table public.company_settings drop constraint if exists company_settings_vat_rate_range;
alter table public.company_settings drop column if exists vat_rate;
