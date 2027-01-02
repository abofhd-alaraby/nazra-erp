-- رجوع OPEN-07 — يشيل الحارس والدالة. ما بيمسش أي بيانات ولا قيود.
\set ON_ERROR_STOP on

do $precheck$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_guard_payment_cancel' and not tgisinternal) then
    raise exception 'ROLLBACK PRECHECK: الحزمة مش متطبقة (trg_guard_payment_cancel مش موجود)';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'cancel_payment') then
    raise exception 'ROLLBACK PRECHECK: public.cancel_payment مش موجود';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'guard_payment_cancel_writer') then
    raise exception 'ROLLBACK PRECHECK: public.guard_payment_cancel_writer مش موجود';
  end if;
end $precheck$;

drop trigger if exists trg_guard_payment_cancel on public.payments;
drop function if exists public.cancel_payment(uuid, text, date);
drop function if exists public.cancel_payment(uuid, text);
drop function if exists public.guard_payment_cancel_writer();

do $post$
begin
  if exists (select 1 from pg_trigger where tgname = 'trg_guard_payment_cancel' and not tgisinternal) then
    raise exception 'ROLLBACK POSTCHECK: المشغّل لسه موجود';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname in ('cancel_payment','guard_payment_cancel_writer')) then
    raise exception 'ROLLBACK POSTCHECK: الدوال لسه موجودة';
  end if;
end $post$;
