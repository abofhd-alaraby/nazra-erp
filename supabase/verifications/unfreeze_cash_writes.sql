-- unfreeze_cash_writes.sql
--
-- إزالة يدوية لتجميد كتابة النقدية (`zz_cash_write_freeze`).
--
-- **متى تستخدمه:** فقط لو 20261225236000 فشلت أو اتوقفت، والتجميد فضل مركّب، والقرار
-- إن الحفظ النقدي يرجع. التجميد **مش بيتشال** لوحده لو 236000 فشلت — ده مقصود.
--
-- ⚠️ تحذير: بعد إزالة التجميد وقبل نجاح 236000، حفظ فاتورة نقدية هيكتب **حركتين** كاش
-- والرصيد هيتزوّد مرتين (العيب اللي الحزمة بتقفله). استخدمه بس لما تكون قررت توقف الحزمة
-- وترجع للسلوك القديم بوعي، أو بعد تطبيق rollback.
--
-- التشغيل:  psql -f unfreeze_cash_writes.sql
-- التحقق:  SELECT count(*) FROM pg_trigger WHERE tgname='zz_cash_write_freeze';  -- لازم 0

BEGIN;

DROP TRIGGER IF EXISTS zz_cash_write_freeze ON public.payments;
REVOKE ALL ON FUNCTION public.block_cash_writes_during_window() FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.block_cash_writes_during_window();

COMMIT;
