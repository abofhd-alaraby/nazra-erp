-- =====================================================================
-- posting_account_map: إضافة PURCHASE_DISCOUNT للقيد.
--
-- المقيس (2026-12-30):
--   · قيد الشغالة  posting_account_map_key_chk = ١٤ مفتاحًا، ومفيش فيهم PURCHASE_DISCOUNT.
--   · مفاتيح الجدول على الشغالة = نفس الـ١٤.
--   · provision_tenant_core (سطر ٨٨٩) و20260506052159 (سطر ٢٢) بيكتبوا PURCHASE_DISCOUNT.
--   ⇒ التجهيز بيفشل على الشغالة كمان، مش على بناء الريبو بس:
--     new row for relation "posting_account_map" violates check constraint
--     "posting_account_map_key_chk".
--
-- القيد الجديد = الـ١٤ اللي الشغالة بتقبلهم + PURCHASE_DISCOUNT.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- =====================================================================

alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;

alter table public.posting_account_map add constraint posting_account_map_key_chk
  check (posting_key = any (array[
    'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
    'INVENTORY','PURCHASE_DISCOUNT','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
    'VAT_PAYABLE','VAT_RECEIVABLE'
  ]::text[]));
