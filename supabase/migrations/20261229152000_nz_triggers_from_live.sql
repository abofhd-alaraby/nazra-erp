-- 20261229152000_nz_triggers_from_live.sql
-- ============================================================================
-- سبب الملف: الدوال الخمسة اللي اتحوّلوا في 20261229151000 تريجرات، ومفيش
-- `create trigger` ليهم في أي ميجريشن. التريجر مش بيتنادى بالاسم، فعدّ المراجع
-- في الريبو مش بيلاقيه — الحكم هنا من كتالوج المنشورة.
--
-- التعريفات مسحوبة من `pg_get_triggerdef` على المنشورة (2026-12-29)، وكلها
-- enabled = O (مفعّلة):
--   dpl_guard_row                          BEFORE DELETE OR UPDATE ON document_posting_log
--   dpl_no_truncate                        BEFORE TRUNCATE ON document_posting_log
--   trg_nz_cn_inventory                    AFTER UPDATE OF status ON credit_notes
--   trg_nz_collect_cash_invoice            AFTER UPDATE OF status, approval_status ON invoices
--   trg_nz_payment_requires_approved_invoice BEFORE INSERT ON payments
--
-- ملاحظة: دي حُرّاس على مسارات فلوس (منع تعديل سجل الترحيل، تحصيل الفاتورة
-- النقدية عند الاعتماد، منع دفعة على فاتورة غير معتمدة). إضافتهم على بناء نضيف
-- بتغيّر السلوك من «مفيش حارس» لـ«حارس شغال» — والبروفة بتتعاد بعدهم.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop trigger if exists dpl_guard_row on public.document_posting_log;
create trigger dpl_guard_row before delete or update on public.document_posting_log
  for each row execute function public.nz_dpl_guard_row();

drop trigger if exists dpl_no_truncate on public.document_posting_log;
create trigger dpl_no_truncate before truncate on public.document_posting_log
  for each statement execute function public.nz_dpl_no_truncate();

drop trigger if exists trg_nz_cn_inventory on public.credit_notes;
create trigger trg_nz_cn_inventory after update of status on public.credit_notes
  for each row execute function public.nz_cn_inventory_trigger();

drop trigger if exists trg_nz_collect_cash_invoice on public.invoices;
create trigger trg_nz_collect_cash_invoice after update of status, approval_status on public.invoices
  for each row execute function public.nz_collect_cash_invoice_on_approval();

drop trigger if exists trg_nz_payment_requires_approved_invoice on public.payments;
create trigger trg_nz_payment_requires_approved_invoice before insert on public.payments
  for each row execute function public.nz_payment_requires_approved_invoice();

do $probe$
declare _n int;
begin
  select count(*) into _n from pg_trigger
   where not tgisinternal
     and tgname in ('dpl_guard_row','dpl_no_truncate','trg_nz_cn_inventory',
                    'trg_nz_collect_cash_invoice','trg_nz_payment_requires_approved_invoice');
  if _n <> 5 then
    raise exception 'NZ_TRIGGERS_PROBE: % تريجر بس — متوقع ٥', _n;
  end if;
  raise notice 'nz triggers: ٥ تريجرات موجودة ومربوطة';
end $probe$;
