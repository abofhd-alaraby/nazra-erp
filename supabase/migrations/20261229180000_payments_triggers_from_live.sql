-- 20261229180000_payments_triggers_from_live
--
-- تريجرين موجودين على لايف ومش موجودين في الملفات. الدالتين نفسهم كانوا
-- اتنقلوا في 20261229172000 بس محدش ركّب عليهم تريجر — يعني موجودين ومش
-- موصولين، وده أخطر نوع: الحماية مكتوبة ومش شغالة.
--
-- التعريفين مأخوذين حرفيًا من pg_get_triggerdef على لايف:
--   trg_guard_payment_customer_matches_invoice | BEFORE INSERT OR UPDATE | payments
--   trg_sync_payment_cash_movement             | AFTER INSERT OR DELETE  | payments
--
-- ملاحظة: `client_expenses` مفيهاش ولا تريجر على لايف كمان (0)، والدالتين
-- block_client_expense_status_change وforce_client_expense_pending موجودين
-- ومش موصولين على لايف. مش عيب تثبيت — ده عيب في الإنتاج نفسه، ومسجّل
-- كبند منفصل. مش بوصلهم هنا لأن كده البناء هيبقى أشد من لايف، وده تغيير
-- سلوك محتاج قرار.

-- الفهرس الفريد اللي الـON CONFLICT جوه sync_payment_cash_movement بيعتمد عليه.
-- موجود على لايف باسم uq_cash_tx_payment_ref ومش موجود في الملفات. من غيره
-- التريجر بيفشل وقت التشغيل: «there is no unique or exclusion constraint
-- matching the ON CONFLICT specification» — يعني أي دفعة نقدية بتترفض.
create unique index if not exists uq_cash_tx_payment_ref
  on public.cash_transactions (reference_type, reference_id)
  where reference_type = 'payment';

drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
create trigger trg_guard_payment_customer_matches_invoice
  before insert or update on public.payments
  for each row execute function public.guard_payment_customer_matches_invoice();

drop trigger if exists trg_sync_payment_cash_movement on public.payments;
create trigger trg_sync_payment_cash_movement
  after insert or delete on public.payments
  for each row execute function public.sync_payment_cash_movement();
