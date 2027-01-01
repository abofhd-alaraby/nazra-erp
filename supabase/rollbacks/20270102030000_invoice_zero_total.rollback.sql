-- تراجع 20270102030000: إزالة حارس الاعتماد، وإعادة حارس الإجمالي عند الإنشاء.
--
-- الانتباه: الحارس اللي بيترجع هنا هو الحارس المعيب اللي بيمنع المسودة
-- والخصم الكامل — بيرجع لأن التراجع بيرجّع الحالة اللي قبل الميجريشن، مش
-- لأنه صح.
--
-- لا BEGIN/COMMIT هنا: المشغّل بيملك المعاملة.

drop trigger if exists trg_nz_invoice_approval_guard on public.invoices;
drop function if exists private.nz_invoice_approval_guard();

create or replace function private.nz_invoice_total_guard()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if coalesce(new.total_amount, 0) <= 0 then
    raise exception 'INVOICE_ZERO_TOTAL: الفاتورة «%» مجموعها صفر — لازم يكون فيها بند واحد على الأقل بكمية أكبر من صفر',
      coalesce(new.invoice_number, new.id::text)
      using errcode = 'NT002';
  end if;
  return new;
end
$function$;

drop trigger if exists trg_nz_invoice_total_guard on public.invoices;
create trigger trg_nz_invoice_total_guard
  before insert or update of total_amount on public.invoices
  for each row execute function private.nz_invoice_total_guard();
