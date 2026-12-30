-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
select set_config('app.writer', 'rollback_20261230190900', true);
select set_config('request.jwt.claims', '{}', true);
-- إزالة دالة أساس التكلفة (بعد إرجاع القيد لتعريفه القديم في 191000).
do $mig$
begin
  if exists (select 1 from pg_proc where proname='create_journal_for_credit_note' and prosrc ilike '%return_cost_basis%') then
    raise exception 'ROLLBACK_ORDER: القيد لسه بيستخدم return_cost_basis — شغّل تراجع 191000 الأول';
  end if;
end
$mig$;
drop function if exists public.return_cost_basis(uuid, uuid, uuid, date);
COMMIT;
