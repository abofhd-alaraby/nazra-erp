-- 20261229183000_expenses_client_guard_triggers
--
-- ثقب على أي قاعدة مبنية من الملفات: `authenticated` عنده GRANT على عمود
-- `status` في `expenses`، وسياسة RLS بتسمح بالتعديل لأي حد عنده
-- expenses:edit، ومفيش تريجر بيمنع. يعني عميل عادي بيقدر يحوّل مصروف من
-- pending لـapproved مباشرة عبر PostgREST، ويقدر كمان يعمله approved من
-- أول إدخال ويحط نفسه approved_by.
--
-- قِسْ على بناء من غير التريجرين:
--   UPDATE 1   (status بقى approved)
--   INSERT 0 1 (status=approved, approved_by=self)
--
-- التريجرين موجودين على لايف ومش موجودين في الملفات. التعريفين مأخوذين من
-- pg_get_triggerdef على لايف حرفيًا.
--
-- ملاحظة: الجدول اسمه `expenses` مش `client_expenses`. الدالتين
-- block_client_expense_status_change وforce_client_expense_pending
-- بيفحصوا current_user IN ('authenticated','anon')، فمسار
-- SECURITY DEFINER (الاعتماد من approve_expense) مش بيتأثر.

drop trigger if exists trg_block_client_expense_status on public.expenses;
create trigger trg_block_client_expense_status
  before update on public.expenses
  for each row execute function public.block_client_expense_status_change();

drop trigger if exists trg_force_client_expense_pending on public.expenses;
create trigger trg_force_client_expense_pending
  before insert on public.expenses
  for each row execute function public.force_client_expense_pending();
